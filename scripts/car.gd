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

## A bullet hit this car (main.gd passes it on to the driver, who loses a heart).
signal shot_at(car: CharacterBody3D, dir: Vector3)

const WHEEL_RADIUS: float = 0.4

var driving: bool = false
## Online: id of the player driving this car ("" = nobody). When someone else drives it,
## `remote` is true and the car just follows their network updates.
var owner_id: String = ""
var remote: bool = false
## Set once the local player has driven it; that player re-sends its position to late joiners.
var moved_by_me: bool = false
## Where the car is parked at the start; it goes back here after it blows up.
var home: Vector3 = Vector3.ZERO
var home_yaw: float = 0.0
var _exploding: bool = false
var _body: Node3D  # all visuals, so the explosion can toss them without moving the collider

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
	_body = Node3D.new()
	add_child(_body)
	Util.box(_body, Vector3(2.0, 0.7, 4.2), Vector3(0.0, 0.7, 0.0), body_color)
	Util.box(_body, Vector3(1.7, 0.6, 2.1), Vector3(0.0, 1.35, 0.3), Color(0.16, 0.18, 0.24))
	Util.box(_body, Vector3(1.74, 0.08, 1.9), Vector3(0.0, 1.68, 0.3), body_color)
	Util.box(_body, Vector3(2.04, 0.12, 0.2), Vector3(0.0, 0.42, -2.1), Color(0.3, 0.3, 0.32))
	Util.box(_body, Vector3(2.04, 0.12, 0.2), Vector3(0.0, 0.42, 2.1), Color(0.3, 0.3, 0.32))
	for sx: float in [-0.65, 0.65]:
		Util.box(_body, Vector3(0.45, 0.18, 0.08), Vector3(sx, 0.78, -2.12), Color(1.0, 0.95, 0.75), 5.0)
		Util.box(_body, Vector3(0.40, 0.15, 0.08), Vector3(sx, 0.78, 2.12), Color(0.9, 0.08, 0.05), 3.0)
	for z: float in [-1.35, 1.35]:
		for x: float in [-1.0, 1.0]:
			_add_wheel(Vector3(x, WHEEL_RADIUS, z), z < 0.0)


func _add_wheel(pos: Vector3, front: bool) -> void:
	var pivot := Node3D.new()
	pivot.position = pos
	_body.add_child(pivot)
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
	# Fast enough: smash through breakable props instead of bouncing off them.
	if driving and before.length() > 6.0:
		for i: int in get_slide_collision_count():
			var other: Object = get_slide_collision(i).get_collider()
			if other != null and other.has_method("smash"):
				other.call("smash")
				velocity = before * 0.75
				return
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
## Drove over a banana peel: the car spins around and loses most of its speed.
func spin_out() -> void:
	velocity *= 0.3
	var t := create_tween()
	t.tween_property(self, "rotation:y", rotation.y + TAU, 0.8).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


func hit(dir: Vector3) -> void:
	shot_at.emit(self, dir)


## Explosion: fireball and smoke, and the car jumps, spins and lands. Driver logic is in main.gd.
func explode() -> void:
	if _exploding:
		return
	_exploding = true
	spawn_explosion(get_parent(), global_position + Vector3(0.0, 1.0, 0.0))
	var visual: Node3D = _body
	var t := create_tween()
	t.set_parallel(true)
	t.tween_property(visual, "position:y", 1.6, 0.35).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	t.tween_property(visual, "rotation:z", 0.6, 0.35)
	t.tween_property(visual, "rotation:x", -0.35, 0.35)
	t.chain().tween_property(visual, "position:y", 0.0, 0.35).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	t.tween_property(visual, "rotation:z", 0.0, 0.35)
	t.tween_property(visual, "rotation:x", 0.0, 0.35)
	t.chain().tween_callback(func() -> void: _exploding = false)


static func spawn_explosion(parent: Node, pos: Vector3) -> void:
	var root := Node3D.new()
	parent.add_child(root)
	root.global_position = pos
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.6, 0.2)
	light.light_energy = 10.0
	light.omni_range = 16.0
	root.add_child(light)
	var t := root.create_tween()
	t.set_parallel(true)
	# [color, final size, grow time, offset, start delay, glowing fire?]
	var parts: Array = [
		[Color(0.2, 0.18, 0.18, 0.85), 4.6, 1.4, Vector3(0.0, 1.0, 0.0), 0.2, false],
		[Color(0.28, 0.25, 0.24, 0.8), 3.6, 1.6, Vector3(1.0, 0.8, -0.7), 0.3, false],
		[Color(0.95, 0.22, 0.04, 0.95), 4.6, 0.4, Vector3(0.3, 0.2, 0.2), 0.0, true],
		[Color(1.0, 0.5, 0.05, 0.95), 3.8, 0.35, Vector3(-0.6, 0.4, -0.3), 0.05, true],
		[Color(1.0, 0.85, 0.3), 2.4, 0.2, Vector3.ZERO, 0.0, true],
	]
	for p: Array in parts:
		var mi := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 0.5
		sphere.height = 1.0
		sphere.radial_segments = 12
		sphere.rings = 6
		mi.mesh = sphere
		var fire: bool = p[5]
		var mat := StandardMaterial3D.new()
		mat.albedo_color = p[0]
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		if fire:
			mat.render_priority = 1  # fire draws over smoke
		mi.material_override = mat
		mi.position = p[3]
		mi.scale = Vector3.ONE * 0.01
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mi)
		var size: float = p[1]
		var dur: float = p[2]
		var delay: float = p[4]
		t.tween_property(mi, "scale", Vector3.ONE * size, dur).set_delay(delay).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
		t.tween_property(mi, "position:y", mi.position.y + (0.6 if fire else 2.2), dur + 0.6).set_delay(delay)
		t.tween_property(mat, "albedo_color:a", 0.0, dur * 0.8 + 0.4).set_delay(delay + dur * 0.5)
	# Flying pieces of the car.
	for i: int in 8:
		var piece := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.35, 0.15, 0.3) * randf_range(0.7, 1.4)
		piece.mesh = box
		var pm := StandardMaterial3D.new()
		pm.albedo_color = Color(0.15, 0.13, 0.12) if i % 2 == 0 else Color(1.0, 0.55, 0.1)
		pm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		piece.material_override = pm
		root.add_child(piece)
		var ang: float = TAU * i / 8.0 + randf_range(-0.3, 0.3)
		var out := Vector3(cos(ang), 0.0, sin(ang)) * randf_range(2.5, 4.5)
		var up: float = randf_range(1.5, 3.0)
		var dur: float = randf_range(0.6, 0.85)
		t.tween_property(piece, "position:x", out.x, dur)
		t.tween_property(piece, "position:z", out.z, dur)
		t.tween_property(piece, "position:y", up, dur * 0.45).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		t.tween_property(piece, "position:y", -1.0, dur * 0.55).set_delay(dur * 0.45).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		t.tween_property(piece, "rotation", Vector3(randf_range(-8, 8), randf_range(-8, 8), randf_range(-8, 8)), dur)
		t.tween_property(piece, "visible", false, 0.0).set_delay(dur)
	t.tween_property(light, "light_energy", 0.0, 0.7)
	t.chain().tween_interval(0.5)
	t.chain().tween_callback(root.queue_free)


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
