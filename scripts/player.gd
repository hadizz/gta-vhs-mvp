extends CharacterBody3D
## On-foot player, hitscan pistol.
## Desktop: the player faces the mouse; W walks toward it, S walks back (no strafing).
## Touch: the left stick walks in any direction and the player faces where it walks.
## Starts unarmed with 3 hearts: loot a gun (20 bullets) to shoot, med kits heal a heart.
## Online, other players can hurt you; main.gd decides when you die and where you respawn.

signal fired(from: Vector3, end: Vector3)
## Tried to shoot without a gun (throttled), so the HUD can say "find a gun".
signal dry_fire

const Avatar := preload("res://scripts/avatar.gd")
const CameraRig := preload("res://scripts/camera_rig.gd")

const MOVE_SPEED: float = 7.0
const SHOOT_COOLDOWN: float = 0.25
const SHOOT_RANGE: float = 60.0
const SPAWN_PROTECTION: float = 1.5
const MAX_HEARTS: int = 3
const GUN_AMMO: int = 20
## Layers: 1 world, 2 player, 3 car (4), 4 dummies (8), 5 remote players (16).
const SHOT_MASK: int = 1 | 4 | 8 | 16

var camera_rig: CameraRig
## Touch mode: no mouse; the player faces where it walks (aim_input, if set, overrides).
var touch_mode: bool = false
var aim_input: Vector2 = Vector2.ZERO
var shirt_color: Color = Avatar.SLOT_COLORS[0]
var hearts: int = MAX_HEARTS
var ammo: int = 0

var _avatar: Avatar
var _aim_point: Vector3 = Vector3.ZERO
var _cooldown: float = 0.0
var _down: bool = false
var _protect: float = 0.0


func _ready() -> void:
	motion_mode = CharacterBody3D.MOTION_MODE_FLOATING
	collision_layer = 2
	collision_mask = 1 | 4 | 8
	var shape := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.4
	cap.height = 1.8
	shape.shape = cap
	shape.position.y = 0.9
	add_child(shape)
	_avatar = Avatar.new()
	_avatar.shirt_color = shirt_color
	add_child(_avatar)


func _physics_process(delta: float) -> void:
	_cooldown = maxf(_cooldown - delta, 0.0)
	_protect = maxf(_protect - delta, 0.0)
	if _down:
		return
	var dir: Vector3
	if touch_mode:
		var input: Vector2 = Input.get_vector("move_left", "move_right", "move_up", "move_down")
		dir = camera_rig.ground_right() * input.x - camera_rig.ground_forward() * input.y
	else:
		_aim()
		# Forward / back along where the player faces (toward the mouse). A and D do nothing.
		var forward := Vector3(-sin(_avatar.rotation.y), 0.0, -cos(_avatar.rotation.y))
		var push: float = Input.get_axis("move_down", "move_up")
		var to_cursor: Vector3 = _aim_point - global_position
		to_cursor.y = 0.0
		if push > 0.0 and to_cursor.length() < 0.6:
			push = 0.0  # standing on the cursor: stop instead of spinning
		dir = forward * push
	velocity = dir * MOVE_SPEED
	move_and_slide()
	global_position.y = 0.0
	if touch_mode:
		_aim()
	if Input.is_action_pressed("shoot") and _cooldown <= 0.0:
		if ammo > 0:
			_shoot()
		else:
			_cooldown = 1.0
			dry_fire.emit()


func yaw() -> float:
	return _avatar.rotation.y


func is_down() -> bool:
	return _down


## True when a hit should count: standing, visible (not in a car) and not just respawned.
func can_be_hit() -> bool:
	return not _down and visible and _protect <= 0.0


func set_name_tag(text: String) -> void:
	_avatar.set_name_tag(text)


func give_gun() -> void:
	ammo = GUN_AMMO
	_avatar.set_armed(true)


func heal() -> void:
	hearts = mini(hearts + 1, MAX_HEARTS)


## Lose hearts. Returns true when this took the last heart (main.gd then knocks us down).
func take_damage(amount: int) -> bool:
	hearts = maxi(hearts - amount, 0)
	_avatar.hurt()
	return hearts == 0


func knock_down(dir: Vector3) -> void:
	_down = true
	velocity = Vector3.ZERO
	_avatar.set_down(true, dir)


func respawn(pos: Vector3) -> void:
	global_position = pos
	_down = false
	_protect = SPAWN_PROTECTION
	hearts = MAX_HEARTS
	ammo = 0
	_avatar.set_down(false)
	_avatar.set_armed(false)


## Raycast from the camera through the mouse onto the ground plane (y = 0).
func _aim() -> void:
	if touch_mode:
		_touch_aim()
		return
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam == null:
		return
	var mouse: Vector2 = get_viewport().get_mouse_position()
	var hit: Variant = Plane(Vector3.UP, 0.0).intersects_ray(cam.project_ray_origin(mouse), cam.project_ray_normal(mouse))
	if hit == null:
		return
	_aim_point = hit
	var to: Vector3 = _aim_point - global_position
	to.y = 0.0
	if to.length() > 0.3:
		_avatar.rotation.y = atan2(-to.x, -to.z)


func _touch_aim() -> void:
	var dir: Vector3 = Vector3.ZERO
	if aim_input.length() > 0.1:
		dir = camera_rig.ground_right() * aim_input.x - camera_rig.ground_forward() * aim_input.y
	elif velocity.length() > 0.1:
		dir = velocity
	dir.y = 0.0
	if dir.length() < 0.01:
		return
	dir = dir.normalized()
	_aim_point = global_position + dir * 10.0
	_avatar.rotation.y = atan2(-dir.x, -dir.z)


func _shoot() -> void:
	_cooldown = SHOOT_COOLDOWN
	ammo -= 1
	if ammo <= 0:
		_avatar.set_armed(false)
	var from: Vector3 = _avatar.muzzle.global_position
	var facing: Vector3 = -_avatar.global_basis.z
	var dir: Vector3 = _aim_point - from
	dir.y = 0.0
	# Aim at the cursor unless it's behind/too close to the muzzle.
	if dir.length() < 1.0 or dir.normalized().dot(facing) < 0.5:
		dir = facing
	dir = Vector3(dir.x, 0.0, dir.z).normalized()

	var to: Vector3 = from + dir * SHOOT_RANGE
	var query := PhysicsRayQueryParameters3D.create(from, to, SHOT_MASK, [get_rid()])
	var result: Dictionary = get_world_3d().direct_space_state.intersect_ray(query)
	var end: Vector3 = to
	if not result.is_empty():
		end = result["position"]
		var collider: Object = result["collider"]
		if collider != null and collider.has_method("hit"):
			collider.call("hit", dir)
	Avatar.spawn_tracer(get_parent(), from, end)
	_avatar.flash()
	fired.emit(from, end)
