extends Node3D
## Fixed-angle orthographic camera that smoothly follows a target.

@export var target: Node3D
@export var follow_speed: float = 5.0
@export var pitch_degrees: float = -45.0
@export var yaw_degrees: float = 45.0
## Seconds of target velocity to look ahead (helps when driving).
@export var look_ahead: float = 0.35

@onready var camera: Camera3D = $Camera3D
## Horizontal extent used when the screen is taller than wide (phones in portrait).
@export var portrait_width: float = 26.0

var _base_size: float = 22.0


func _ready() -> void:
	rotation = Vector3(deg_to_rad(pitch_degrees), deg_to_rad(yaw_degrees), 0.0)
	_base_size = camera.size


func _process(delta: float) -> void:
	_fit_aspect()
	if target == null:
		return
	var w: float = 1.0 - exp(-follow_speed * delta)
	global_position = global_position.lerp(_goal(), w)


## Landscape: fixed visible height. Portrait: fixed visible width, so phones still see the street.
func _fit_aspect() -> void:
	var vs: Vector2 = get_viewport().get_visible_rect().size
	if vs.y > vs.x:
		camera.keep_aspect = Camera3D.KEEP_WIDTH
		camera.size = portrait_width
	else:
		camera.keep_aspect = Camera3D.KEEP_HEIGHT
		camera.size = _base_size


func set_target(new_target: Node3D, snap: bool = false) -> void:
	target = new_target
	if snap and target != null:
		global_position = _goal()


func _goal() -> Vector3:
	var p: Vector3 = target.global_position
	var body := target as CharacterBody3D
	if body != null:
		p += Vector3(body.velocity.x, 0.0, body.velocity.z) * look_ahead
	return p


## Screen "up" direction projected on the ground.
func ground_forward() -> Vector3:
	var f: Vector3 = -global_basis.z
	f.y = 0.0
	return f.normalized()


## Screen "right" direction projected on the ground.
func ground_right() -> Vector3:
	var r: Vector3 = global_basis.x
	r.y = 0.0
	return r.normalized()
