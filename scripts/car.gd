extends CharacterBody3D
## Arcade car on a CharacterBody3D: throttle/brake, speed-scaled steering,
## lateral grip (a little drift), drag, wall bounce, and dummy run-overs.

const Util := preload("res://scripts/mesh_util.gd")

@export var max_speed: float = 24.0
@export var max_reverse: float = 8.0
@export var accel: float = 14.0
@export var reverse_accel: float = 9.0
@export var brake_force: float = 30.0
@export var drag: float = 0.3
@export var rolling_friction: float = 5.0
## Yaw rate (rad/s) at full lock once the car is moving at speed.
@export var steer_speed: float = 2.4
## Higher = less sideways sliding.
@export var grip: float = 5.0
@export var bounce: float = 0.35
@export var runover_speed: float = 5.0
@export var body_color: Color = Color(0.88, 0.70, 0.26)

const WHEEL_RADIUS: float = 0.4

var driving: bool = false
## Online: id of the player driving this car ("" = nobody). When someone else drives it,
## `remote` is true and the car just follows their network updates.
var owner_id: String = ""
var remote: bool = false
## Set once the local player has driven it; that player re-sends its position to late joiners.
var moved_by_me: bool = false

const NET_SMOOTHING: float = 12.0
var _net_pos: Vector3 = Vector3.ZERO
var _net_yaw: float = 0.0
var _net_speed: float = 0.0
var _net_steer: float = 0.0

var _steer: float = 0.0
var _front_pivots: Array[Node3D] = []
var _spinners: Array[Node3D] = []


func _ready() -> void:
	add_to_group("car")
	motion_mode = CharacterBody3D.MOTION_MODE_FLOATING
	collision_layer = 4
	collision_mask = 1 | 2 | 4  # buildings, the local player, other cars
	var shape := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(2.0, 1.3, 4.2)
	shape.shape = bs
	shape.position.y = 0.85
	add_child(shape)
	_build_visual()


func _build_visual() -> void:
	Util.box(self, Vector3(2.0, 0.7, 4.2), Vector3(0.0, 0.7, 0.0), body_color)
	Util.box(self, Vector3(1.7, 0.6, 2.1), Vector3(0.0, 1.35, 0.3), Color(0.16, 0.18, 0.24))
	Util.box(self, Vector3(1.74, 0.08, 1.9), Vector3(0.0, 1.68, 0.3), body_color)
	Util.box(self, Vector3(2.04, 0.12, 0.2), Vector3(0.0, 0.42, -2.1), Color(0.3, 0.3, 0.32))
	Util.box(self, Vector3(2.04, 0.12, 0.2), Vector3(0.0, 0.42, 2.1), Color(0.3, 0.3, 0.32))
	for sx: float in [-0.65, 0.65]:
		Util.box(self, Vector3(0.45, 0.18, 0.08), Vector3(sx, 0.78, -2.12), Color(1.0, 0.95, 0.75), 5.0)
		Util.box(self, Vector3(0.40, 0.15, 0.08), Vector3(sx, 0.78, 2.12), Color(0.9, 0.08, 0.05), 3.0)
	for z: float in [-1.35, 1.35]:
		for x: float in [-1.0, 1.0]:
			_add_wheel(Vector3(x, WHEEL_RADIUS, z), z < 0.0)


func _add_wheel(pos: Vector3, front: bool) -> void:
	var pivot := Node3D.new()
	pivot.position = pos
	add_child(pivot)
	var spinner := Node3D.new()
	pivot.add_child(spinner)
	var tire: MeshInstance3D = Util.cylinder(spinner, WHEEL_RADIUS, 0.34, Vector3.ZERO, Color(0.08, 0.08, 0.09))
	tire.rotation.z = PI * 0.5
	# A light "spoke" so the spin is visible.
	Util.box(spinner, Vector3(0.36, 0.5, 0.12), Vector3.ZERO, Color(0.7, 0.7, 0.72))
	_spinners.append(spinner)
	if front:
		_front_pivots.append(pivot)


func _physics_process(delta: float) -> void:
	if remote:
		_follow_network(delta)
		return
	var throttle: float = 0.0
	var steer_in: float = 0.0
	if driving:
		throttle = Input.get_axis("move_down", "move_up")
		steer_in = Input.get_axis("move_right", "move_left")
	_steer = move_toward(_steer, steer_in, delta * 5.0)

	var v := Vector3(velocity.x, 0.0, velocity.z)
	var fwd: Vector3 = -global_basis.z
	var f_speed: float = v.dot(fwd)
	var new_f: float = f_speed
	if throttle > 0.0:
		new_f += (brake_force if f_speed < -0.1 else accel) * throttle * delta
	elif throttle < 0.0:
		new_f += (brake_force if f_speed > 0.1 else reverse_accel) * throttle * delta
	else:
		new_f = move_toward(new_f, 0.0, rolling_friction * delta)
	new_f -= new_f * drag * delta
	new_f = clampf(new_f, -max_reverse, max_speed)
	v += fwd * (new_f - f_speed)

	# Steering scales with speed (no turning on the spot), reversed when backing up.
	var steer_factor: float = clampf(new_f / 7.0, -1.0, 1.0)
	rotate_y(_steer * steer_speed * steer_factor * delta)

	# Re-project velocity on the new heading; damp the sideways part (grip/drift).
	fwd = -global_basis.z
	var right: Vector3 = global_basis.x
	var f2: float = v.dot(fwd)
	var l2: float = lerpf(v.dot(right), 0.0, 1.0 - exp(-grip * delta))
	velocity = fwd * f2 + right * l2

	var before: Vector3 = velocity
	move_and_slide()
	_bounce_off_walls(before)
	global_position.y = 0.0
	velocity.y = 0.0

	_animate_wheels(f2, delta)
	_run_over_dummies()


func _bounce_off_walls(before: Vector3) -> void:
	for i: int in get_slide_collision_count():
		var n: Vector3 = get_slide_collision(i).get_normal()
		n.y = 0.0
		if n.length() < 0.1:
			continue
		n = n.normalized()
		if before.dot(n) < -3.0:
			velocity = before.bounce(n) * bounce
			return


func _animate_wheels(f_speed: float, delta: float) -> void:
	for s: Node3D in _spinners:
		s.rotate_x(-f_speed * delta / WHEEL_RADIUS)
	for p: Node3D in _front_pivots:
		p.rotation.y = _steer * 0.45


func _run_over_dummies() -> void:
	var speed: float = Vector2(velocity.x, velocity.z).length()
	if speed < runover_speed:
		return
	var inv: Transform3D = global_transform.affine_inverse()
	for n: Node in get_tree().get_nodes_in_group("hittable"):
		var d := n as Node3D
		if d == null or not d.has_method("hit"):
			continue
		var local: Vector3 = inv * d.global_position
		if absf(local.x) < 1.4 and absf(local.z) < 2.6:
			d.call("hit_by_car" if d.has_method("hit_by_car") else "hit", velocity.normalized())


# --- Network ------------------------------------------------------------

## Forward speed along the nose, for the network packet (wheel spin on other screens).
func forward_speed() -> float:
	return velocity.dot(-global_basis.z)


func steer_amount() -> float:
	return _steer


## Latest state from the remote driver.
func apply_remote(x: float, z: float, yaw: float, speed: float, steer: float) -> void:
	_net_pos = Vector3(x, 0.0, z)
	_net_yaw = yaw
	_net_speed = speed
	_net_steer = steer


func set_remote(on: bool) -> void:
	if on == remote:
		return
	remote = on
	velocity = Vector3.ZERO
	if not on:
		# Driver got out: park exactly where they last reported.
		global_position = _net_pos
		rotation.y = _net_yaw
	_net_pos = global_position
	_net_yaw = rotation.y
	_net_speed = 0.0
	_net_steer = 0.0


## Hard placement (late-join snapshot or respawned car).
func place(x: float, z: float, yaw: float) -> void:
	global_position = Vector3(x, 0.0, z)
	rotation.y = yaw
	velocity = Vector3.ZERO
	_net_pos = global_position
	_net_yaw = yaw


func _follow_network(delta: float) -> void:
	var w: float = 1.0 - exp(-NET_SMOOTHING * delta)
	if global_position.distance_to(_net_pos) > 10.0:
		global_position = _net_pos
	else:
		global_position = global_position.lerp(_net_pos, w)
	rotation.y = lerp_angle(rotation.y, _net_yaw, w)
	_steer = _net_steer
	_animate_wheels(_net_speed, delta)
