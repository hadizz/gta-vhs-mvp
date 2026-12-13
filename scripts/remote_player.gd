extends StaticBody3D
## Another player in an online room. Moved by network state (smoothed), shot by local
## bullets: a local hit only asks the owner to fall over (hit_requested); the owner decides.

signal hit_requested(peer_id: String, dir: Vector3, damage: int)

const Avatar := preload("res://scripts/avatar.gd")
const Util := preload("res://scripts/mesh_util.gd")
const HEART_ON := Color(0.95, 0.15, 0.2)
const HEART_OFF := Color(0.25, 0.22, 0.25)

const SMOOTHING: float = 14.0
const SNAP_DISTANCE: float = 8.0
## A car touching someone keeps "hitting" every frame; only count it once a second.
const CAR_HIT_COOLDOWN: float = 1.0

var peer_id: String = ""
var slot: int = 0
var player_name: String = "PLAYER"

var _avatar: Avatar
var _shape: CollisionShape3D
var _target_pos: Vector3 = Vector3.ZERO
var _target_yaw: float = 0.0
var _has_state: bool = false
var _down: bool = false
var _in_car: bool = false
var _hit_cooldown: float = 0.0
var _hearts: int = 3
var _heart_mats: Array[StandardMaterial3D] = []
var _heart_root: Node3D


func _ready() -> void:
	add_to_group("hittable")
	collision_layer = 16
	collision_mask = 0
	_shape = CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.45
	cap.height = 1.9
	_shape.shape = cap
	_shape.position.y = 0.95
	add_child(_shape)
	_avatar = Avatar.new()
	_avatar.shirt_color = Avatar.SLOT_COLORS[slot % Avatar.SLOT_COLORS.size()]
	add_child(_avatar)
	_avatar.set_name_tag(player_name)
	# Three little hearts floating above the head.
	_heart_root = Node3D.new()
	_heart_root.position.y = 2.55
	add_child(_heart_root)
	for i: int in 3:
		var mi: MeshInstance3D = Util.box(_heart_root, Vector3(0.28, 0.28, 0.28), Vector3((i - 1) * 0.4, 0.0, 0.0), HEART_ON, 1.2)
		mi.rotation.z = PI * 0.25
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_heart_mats.append(mi.mesh.surface_get_material(0))
	visible = false  # until the first state packet arrives


func _physics_process(delta: float) -> void:
	_hit_cooldown = maxf(_hit_cooldown - delta, 0.0)
	if not _has_state:
		return
	if global_position.distance_to(_target_pos) > SNAP_DISTANCE:
		global_position = _target_pos
	else:
		global_position = global_position.lerp(_target_pos, 1.0 - exp(-SMOOTHING * delta))
	_avatar.rotation.y = lerp_angle(_avatar.rotation.y, _target_yaw, 1.0 - exp(-SMOOTHING * delta))


## msg: {x, z, r, c (car index or -1), d (1 = knocked down)}
func apply_state(msg: Dictionary) -> void:
	_target_pos = Vector3(float(msg.get("x", 0.0)), 0.0, float(msg.get("z", 0.0)))
	_target_yaw = float(msg.get("r", 0.0))
	if not _has_state:
		_has_state = true
		global_position = _target_pos
		_avatar.rotation.y = _target_yaw
	var in_car: bool = int(msg.get("c", -1)) >= 0
	if in_car != _in_car:
		_in_car = in_car
	visible = not _in_car
	_avatar.set_armed(int(msg.get("a", 0)) == 1)
	var hearts: int = int(msg.get("h", 3))
	if hearts < _hearts and hearts > 0:
		_avatar.hurt()
	if hearts != _hearts:
		_hearts = hearts
		for i: int in _heart_mats.size():
			var on: bool = i < _hearts
			_heart_mats[i].albedo_color = HEART_ON if on else HEART_OFF
			_heart_mats[i].emission_enabled = on
	var down: bool = int(msg.get("d", 0)) == 1
	if down != _down:
		_down = down
		_avatar.set_down(down, Vector3(float(msg.get("dx", 0.0)), 0.0, float(msg.get("dz", 1.0))))
	collision_layer = 0 if (_in_car or _down) else 16
	_heart_root.visible = not _down and not _in_car


func show_shot() -> void:
	_avatar.flash()


func is_down() -> bool:
	return _down


## A local bullet hit this player: costs them 1 heart (their game decides).
func hit(dir: Vector3) -> void:
	if _down or _in_car:
		return
	hit_requested.emit(peer_id, dir, 1)


## The car the local player drives ran into this player: all 3 hearts.
func hit_by_car(dir: Vector3) -> void:
	if _down or _in_car or _hit_cooldown > 0.0:
		return
	_hit_cooldown = CAR_HIT_COOLDOWN
	hit_requested.emit(peer_id, dir, 3)
