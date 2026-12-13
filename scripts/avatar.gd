extends Node3D
## Character look shared by the local player and remote players:
## body boxes, pistol, muzzle flash, knock-down / get-up animation, bullet tracers.

const Util := preload("res://scripts/mesh_util.gd")

const TRACER_TIME: float = 0.05
## Shirt colors per player slot (0 = host / solo).
const SLOT_COLORS: Array[Color] = [
	Color(0.80, 0.42, 0.55), Color(0.30, 0.62, 0.80), Color(0.50, 0.75, 0.32), Color(0.92, 0.58, 0.22),
	Color(0.62, 0.40, 0.85), Color(0.92, 0.92, 0.90), Color(0.85, 0.22, 0.22), Color(0.20, 0.72, 0.66),
]

var shirt_color: Color = SLOT_COLORS[0]
var muzzle: Marker3D

var _pivot: Node3D
var _gun: MeshInstance3D
var _tint_mats: Array[StandardMaterial3D] = []
var _tint_colors: Array[Color] = []
var _name_tag: Label3D
var _flash: OmniLight3D
var _flash_mesh: MeshInstance3D


func _ready() -> void:
	_pivot = Node3D.new()
	add_child(_pivot)
	Util.box(_pivot, Vector3(0.6, 0.7, 0.35), Vector3(0.0, 0.35, 0.0), Color(0.20, 0.22, 0.30))
	Util.box(_pivot, Vector3(0.75, 0.8, 0.42), Vector3(0.0, 1.1, 0.0), shirt_color)
	Util.box(_pivot, Vector3(0.42, 0.42, 0.42), Vector3(0.0, 1.73, 0.0), Color(0.86, 0.68, 0.52))
	Util.box(_pivot, Vector3(0.44, 0.12, 0.44), Vector3(0.0, 1.96, 0.02), Color(0.15, 0.12, 0.10))
	# Arm + pistol on the right hand side, pointing forward (-Z).
	Util.box(_pivot, Vector3(0.16, 0.16, 0.5), Vector3(0.32, 1.2, -0.3), shirt_color)
	_gun = Util.box(_pivot, Vector3(0.12, 0.16, 0.42), Vector3(0.32, 1.24, -0.68), Color(0.12, 0.12, 0.13))
	_gun.visible = false
	for child: Node in _pivot.get_children():
		var mi := child as MeshInstance3D
		if mi != null and mi != _gun:
			var m: StandardMaterial3D = mi.mesh.surface_get_material(0)
			_tint_mats.append(m)
			_tint_colors.append(m.albedo_color)
	muzzle = Marker3D.new()
	muzzle.position = Vector3(0.32, 1.26, -0.95)
	_pivot.add_child(muzzle)
	_flash = OmniLight3D.new()
	_flash.light_color = Color(1.0, 0.8, 0.45)
	_flash.omni_range = 5.0
	_flash.light_energy = 0.0
	muzzle.add_child(_flash)
	_flash_mesh = Util.box(muzzle, Vector3(0.25, 0.25, 0.25), Vector3.ZERO, Color(1.0, 0.85, 0.4), 6.0)
	_flash_mesh.visible = false


## Name floating above the head (always faces the camera).
func set_name_tag(text: String, height: float = 2.95) -> void:
	if _name_tag == null:
		_name_tag = Label3D.new()
		_name_tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		_name_tag.no_depth_test = true
		_name_tag.fixed_size = true
		_name_tag.pixel_size = 0.0028
		_name_tag.font_size = 30
		_name_tag.outline_size = 8
		_name_tag.modulate = shirt_color.lightened(0.45)
		var font := SystemFont.new()
		font.font_names = PackedStringArray(["Menlo", "Monaco", "Courier New", "monospace"])
		font.font_weight = 700
		_name_tag.font = font
		add_child(_name_tag)
	_name_tag.position.y = height
	_name_tag.text = text


## Show or hide the pistol (players start unarmed and must loot a gun).
func set_armed(on: bool) -> void:
	if _gun != null:
		_gun.visible = on


## Quick red flash when losing a heart.
func hurt() -> void:
	for m: StandardMaterial3D in _tint_mats:
		m.albedo_color = Color(1.0, 0.15, 0.1)
	get_tree().create_timer(0.15).timeout.connect(_untint)


func _untint() -> void:
	for i: int in _tint_mats.size():
		_tint_mats[i].albedo_color = _tint_colors[i]


func flash() -> void:
	_flash.light_energy = 6.0
	_flash_mesh.visible = true
	var tw: Tween = create_tween()
	tw.tween_property(_flash, "light_energy", 0.0, 0.06)
	tw.parallel().tween_callback(_hide_flash_mesh).set_delay(0.04)


func _hide_flash_mesh() -> void:
	_flash_mesh.visible = false


## Tip over away from dir (on = true) or stand back up (on = false).
func set_down(on: bool, dir: Vector3 = Vector3.FORWARD) -> void:
	var target: Quaternion = Quaternion.IDENTITY
	if on:
		var flat := Vector3(dir.x, 0.0, dir.z)
		if flat.length() < 0.01:
			flat = Vector3.FORWARD
		# Undo our own yaw so the fall direction is in world space.
		var local_dir: Vector3 = (global_basis.inverse() * flat).normalized()
		target = Quaternion(Vector3.UP.cross(local_dir).normalized(), PI * 0.5)
	var tw: Tween = create_tween()
	tw.tween_property(_pivot, "quaternion", target, 0.3 if on else 0.25) \
		.set_trans(Tween.TRANS_BOUNCE if on else Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


## Thin glowing box from `from` to `end` that fades out quickly.
static func spawn_tracer(parent: Node, from: Vector3, end: Vector3) -> void:
	var length: float = from.distance_to(end)
	if length < 0.05:
		return
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color(1.0, 0.92, 0.55, 1.0)
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.06, 0.06, length)
	mesh.material = m
	var tracer := MeshInstance3D.new()
	tracer.mesh = mesh
	tracer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(tracer)
	tracer.global_position = (from + end) * 0.5
	tracer.look_at(end, Vector3.UP)
	var tw: Tween = tracer.create_tween()
	tw.tween_property(m, "albedo_color:a", 0.0, TRACER_TIME)
	tw.tween_callback(tracer.queue_free)
