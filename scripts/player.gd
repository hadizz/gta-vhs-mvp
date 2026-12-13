extends CharacterBody3D
## On-foot player: camera-relative WASD movement, mouse aim, hitscan pistol.

const Util := preload("res://scripts/mesh_util.gd")
const CameraRig := preload("res://scripts/camera_rig.gd")

const MOVE_SPEED: float = 7.0
const SHOOT_COOLDOWN: float = 0.25
const SHOOT_RANGE: float = 60.0
const TRACER_TIME: float = 0.05
## Layers: 1 world, 2 player, 3 car (value 4), 4 dummies (value 8).
const SHOT_MASK: int = 1 | 4 | 8

var camera_rig: CameraRig
## Touch mode: aim comes from the on-screen stick (aim_input, screen space, y down)
## instead of the mouse; with no aim input the player faces where it walks.
var touch_mode: bool = false
var aim_input: Vector2 = Vector2.ZERO

var _visual: Node3D
var _muzzle: Marker3D
var _flash: OmniLight3D
var _flash_mesh: MeshInstance3D
var _aim_point: Vector3 = Vector3.ZERO
var _cooldown: float = 0.0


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
	_build_visual()


func _build_visual() -> void:
	_visual = Node3D.new()
	add_child(_visual)
	Util.box(_visual, Vector3(0.6, 0.7, 0.35), Vector3(0.0, 0.35, 0.0), Color(0.20, 0.22, 0.30))
	Util.box(_visual, Vector3(0.75, 0.8, 0.42), Vector3(0.0, 1.1, 0.0), Color(0.80, 0.42, 0.55))
	Util.box(_visual, Vector3(0.42, 0.42, 0.42), Vector3(0.0, 1.73, 0.0), Color(0.86, 0.68, 0.52))
	Util.box(_visual, Vector3(0.44, 0.12, 0.44), Vector3(0.0, 1.96, 0.02), Color(0.15, 0.12, 0.10))
	# Arm + pistol on the right hand side, pointing forward (-Z).
	Util.box(_visual, Vector3(0.16, 0.16, 0.5), Vector3(0.32, 1.2, -0.3), Color(0.80, 0.42, 0.55))
	Util.box(_visual, Vector3(0.12, 0.16, 0.42), Vector3(0.32, 1.24, -0.68), Color(0.12, 0.12, 0.13))
	_muzzle = Marker3D.new()
	_muzzle.position = Vector3(0.32, 1.26, -0.95)
	_visual.add_child(_muzzle)
	_flash = OmniLight3D.new()
	_flash.light_color = Color(1.0, 0.8, 0.45)
	_flash.omni_range = 5.0
	_flash.light_energy = 0.0
	_muzzle.add_child(_flash)
	_flash_mesh = Util.box(_muzzle, Vector3(0.25, 0.25, 0.25), Vector3.ZERO, Color(1.0, 0.85, 0.4), 6.0)
	_flash_mesh.visible = false


func _physics_process(delta: float) -> void:
	_cooldown = maxf(_cooldown - delta, 0.0)
	var input: Vector2 = Input.get_vector("move_left", "move_right", "move_up", "move_down")
	var dir: Vector3 = camera_rig.ground_right() * input.x - camera_rig.ground_forward() * input.y
	velocity = dir * MOVE_SPEED
	move_and_slide()
	global_position.y = 0.0
	_aim()
	if Input.is_action_pressed("shoot") and _cooldown <= 0.0:
		_shoot()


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
		_visual.rotation.y = atan2(-to.x, -to.z)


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
	_visual.rotation.y = atan2(-dir.x, -dir.z)


func _shoot() -> void:
	_cooldown = SHOOT_COOLDOWN
	var from: Vector3 = _muzzle.global_position
	var facing: Vector3 = -_visual.global_basis.z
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
	_spawn_tracer(from, end)
	_muzzle_flash()


func _spawn_tracer(from: Vector3, end: Vector3) -> void:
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
	get_parent().add_child(tracer)
	tracer.global_position = (from + end) * 0.5
	tracer.look_at(end, Vector3.UP)
	var tw: Tween = tracer.create_tween()
	tw.tween_property(m, "albedo_color:a", 0.0, TRACER_TIME)
	tw.tween_callback(tracer.queue_free)


func _muzzle_flash() -> void:
	_flash.light_energy = 6.0
	_flash_mesh.visible = true
	var tw: Tween = create_tween()
	tw.tween_property(_flash, "light_energy", 0.0, 0.06)
	tw.parallel().tween_callback(_hide_flash_mesh).set_delay(0.04)


func _hide_flash_mesh() -> void:
	_flash_mesh.visible = false
