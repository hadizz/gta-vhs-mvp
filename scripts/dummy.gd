extends StaticBody3D
## Target dummy: flashes red when hit, tips over, respawns after a delay.

signal killed(dir: Vector3)

const Util := preload("res://scripts/mesh_util.gd")

const RESPAWN_TIME: float = 4.0
const HIT_COLOR := Color(1.0, 0.1, 0.08)

@export var body_color: Color = Color(0.85, 0.65, 0.25)

var _pivot: Node3D
var _mats: Array[StandardMaterial3D] = []
var _base_colors: Array[Color] = []
var _down: bool = false


func _ready() -> void:
	add_to_group("dummy")
	add_to_group("hittable")
	collision_layer = 8
	collision_mask = 0
	var shape := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.45
	cap.height = 1.9
	shape.shape = cap
	shape.position.y = 0.95
	add_child(shape)

	_pivot = Node3D.new()
	add_child(_pivot)
	_track(Util.box(_pivot, Vector3(0.8, 0.12, 0.8), Vector3(0.0, 0.06, 0.0), Color(0.25, 0.22, 0.20)))
	_track(Util.capsule(_pivot, 0.38, 1.4, Vector3(0.0, 0.85, 0.0), body_color))
	_track(Util.sphere(_pivot, 0.26, Vector3(0.0, 1.75, 0.0), body_color.lightened(0.2)))
	_track(Util.box(_pivot, Vector3(0.36, 0.36, 0.1), Vector3(0.0, 1.05, -0.36), Color(0.95, 0.95, 0.9)))


func _track(mi: MeshInstance3D) -> void:
	var m: StandardMaterial3D = mi.mesh.surface_get_material(0)
	_mats.append(m)
	_base_colors.append(m.albedo_color)


func is_down() -> bool:
	return _down


## Called by bullets (and by the car when running a dummy over).
func hit(dir: Vector3) -> void:
	if _down:
		return
	_knock(dir)
	killed.emit(dir)


## Same as hit, but for hits that happened on another player's screen (no kill credit).
func hit_silent(dir: Vector3) -> void:
	if not _down:
		_knock(dir)


func _knock(dir: Vector3) -> void:
	_down = true
	collision_layer = 0

	for m: StandardMaterial3D in _mats:
		m.albedo_color = HIT_COLOR
	var flat := Vector3(dir.x, 0.0, dir.z)
	if flat.length() < 0.01:
		flat = Vector3.FORWARD
	var axis: Vector3 = Vector3.UP.cross(flat.normalized()).normalized()
	var tw: Tween = create_tween()
	tw.tween_property(_pivot, "quaternion", Quaternion(axis, PI * 0.5), 0.3) \
		.set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_callback(_restore_colors).set_delay(0.15)
	tw.tween_interval(RESPAWN_TIME)
	tw.tween_callback(_respawn)


func _restore_colors() -> void:
	for i: int in _mats.size():
		_mats[i].albedo_color = _base_colors[i]


func _respawn() -> void:
	_pivot.quaternion = Quaternion.IDENTITY
	_pivot.scale = Vector3(0.01, 0.01, 0.01)
	var tw: Tween = create_tween()
	tw.tween_property(_pivot, "scale", Vector3.ONE, 0.35).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	collision_layer = 8
	_down = false
