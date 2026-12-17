extends CharacterBody3D
## On-foot player, hitscan pistol.
## Desktop: the player faces the mouse; W walks toward it, S walks back (no strafing).
## Touch: the left stick walks in any direction and the player faces where it walks.
## Starts unarmed with 3 hearts. Loot a pistol, SMG or shotgun (one gun at a time), grenades
## (G) and banana peels (B); med kits heal a heart.
## Online, other players can hurt you; main.gd decides when you die and where you respawn.

signal fired(from: Vector3, end: Vector3)
## Throw a grenade from `from` to land at `target` (main.gd syncs and explodes it).
signal grenade_thrown(from: Vector3, target: Vector3)
## Drop a banana peel at `pos`.
signal banana_dropped(pos: Vector3)

const Avatar := preload("res://scripts/avatar.gd")
const CameraRig := preload("res://scripts/camera_rig.gd")

const MOVE_SPEED: float = 7.0
const SHOOT_COOLDOWN: float = 0.25
const SHOOT_RANGE: float = 60.0
const SPAWN_PROTECTION: float = 1.5
const MAX_HEARTS: int = 3
const GUN_AMMO: int = 20
const MAX_THROWABLES: int = 5
const GRENADE_RANGE: float = 14.0
## Gun types: bullets per pickup, seconds between shots, pellets per shot, spread (radians),
## range and HUD name.
const WEAPONS: Dictionary = {
	"gun": {"ammo": 20, "cd": 0.25, "pellets": 1, "spread": 0.0, "range": 60.0, "name": "PISTOL"},
	"smg": {"ammo": 40, "cd": 0.09, "pellets": 1, "spread": 0.07, "range": 45.0, "name": "SMG"},
	"shotgun": {"ammo": 8, "cd": 0.75, "pellets": 6, "spread": 0.32, "range": 18.0, "name": "SHOTGUN"},
}
## Layers: 1 world, 2 player, 3 car (4), 4 dummies (8), 5 remote players (16).
const SHOT_MASK: int = 1 | 4 | 8 | 16

var camera_rig: CameraRig
## Touch mode: no mouse; the player faces where it walks (aim_input, if set, overrides).
var touch_mode: bool = false
var aim_input: Vector2 = Vector2.ZERO
var shirt_color: Color = Avatar.SLOT_COLORS[0]
var hearts: int = MAX_HEARTS
var ammo: int = 0
## Current gun ("" when unarmed), and how many grenades / banana peels you carry.
var weapon: String = ""
var grenades: int = 0
var bananas: int = 0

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
	if Input.is_action_pressed("shoot") and _cooldown <= 0.0 and ammo > 0:
		_shoot()
	if Input.is_action_just_pressed("grenade") and grenades > 0:
		_throw_grenade()
	if Input.is_action_just_pressed("banana") and bananas > 0:
		bananas -= 1
		var back := Vector3(sin(_avatar.rotation.y), 0.0, cos(_avatar.rotation.y))
		banana_dropped.emit(global_position + back * 1.2)  # behind you, for whoever chases


func yaw() -> float:
	return _avatar.rotation.y


func is_down() -> bool:
	return _down


## True when a hit should count: standing, visible (not in a car) and not just respawned.
func can_be_hit() -> bool:
	return not _down and visible and _protect <= 0.0


func give_gun() -> void:
	give_weapon("gun")


func give_weapon(type: String) -> void:
	weapon = type
	ammo = int(WEAPONS[type]["ammo"])
	_avatar.set_armed(true)


func weapon_name() -> String:
	return str(WEAPONS[weapon]["name"]) if WEAPONS.has(weapon) else ""


## Would picking up this item help? (full ammo of the same gun, or full pockets, = no)
func wants(type: String) -> bool:
	match type:
		"gun", "smg", "shotgun":
			return type != weapon or ammo < int(WEAPONS[type]["ammo"])
		"nade":
			return grenades < MAX_THROWABLES
		"banana":
			return bananas < MAX_THROWABLES
		"med":
			return hearts < MAX_HEARTS
	return false


func add_throwables(type: String) -> void:
	if type == "nade":
		grenades = mini(grenades + 3, MAX_THROWABLES)
	else:
		bananas = mini(bananas + 3, MAX_THROWABLES)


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


## Slipped on a banana peel: fall over, get up again after a moment (if still alive).
func slip(dir: Vector3) -> void:
	knock_down(dir)
	get_tree().create_timer(1.3).timeout.connect(func() -> void:
		if _down and hearts > 0:
			_down = false
			_avatar.set_down(false))


func respawn(pos: Vector3) -> void:
	global_position = pos
	_down = false
	_protect = SPAWN_PROTECTION
	hearts = MAX_HEARTS
	ammo = 0
	weapon = ""
	grenades = 0
	bananas = 0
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


func _throw_grenade() -> void:
	grenades -= 1
	var from: Vector3 = global_position + Vector3(0.0, 1.4, 0.0)
	var facing := Vector3(-sin(_avatar.rotation.y), 0.0, -cos(_avatar.rotation.y))
	var to: Vector3 = _aim_point - global_position
	to.y = 0.0
	var dist: float = clampf(to.length(), 4.0, GRENADE_RANGE)
	if to.length() < 0.5 or to.normalized().dot(facing) < 0.3:
		to = facing
	var target: Vector3 = global_position + to.normalized() * dist
	_avatar.flash()
	grenade_thrown.emit(from, Vector3(target.x, 0.0, target.z))


func _shoot() -> void:
	var w: Dictionary = WEAPONS.get(weapon, WEAPONS["gun"])
	_cooldown = float(w["cd"])
	ammo -= 1
	if ammo <= 0:
		weapon = ""
		_avatar.set_armed(false)
	var from: Vector3 = _avatar.muzzle.global_position
	var facing: Vector3 = -_avatar.global_basis.z
	var aim: Vector3 = _aim_point - from
	aim.y = 0.0
	# Aim at the cursor unless it's behind/too close to the muzzle.
	if aim.length() < 1.0 or aim.normalized().dot(facing) < 0.5:
		aim = facing
	aim = Vector3(aim.x, 0.0, aim.z).normalized()
	var spread: float = float(w["spread"])
	var pellets: int = int(w["pellets"])
	for i: int in pellets:
		var angle: float = 0.0
		if pellets > 1:
			angle = lerpf(-spread, spread, float(i) / float(pellets - 1)) + randf_range(-0.03, 0.03)
		elif spread > 0.0:
			angle = randf_range(-spread, spread)
		var dir: Vector3 = aim.rotated(Vector3.UP, angle)
		var to: Vector3 = from + dir * float(w["range"])
		var query := PhysicsRayQueryParameters3D.create(from, to, SHOT_MASK, [get_rid()])
		var result: Dictionary = get_world_3d().direct_space_state.intersect_ray(query)
		var end: Vector3 = to
		if not result.is_empty():
			end = result["position"]
			var collider: Object = result["collider"]
			if collider != null and collider.has_method("hit"):
				collider.call("hit", dir)
		Avatar.spawn_tracer(get_parent(), from, end)
		fired.emit(from, end)
	_avatar.flash()
