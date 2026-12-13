extends Node3D
## Builds the world from primitives, spawns player/car/dummies, handles global input.

const Util := preload("res://scripts/mesh_util.gd")
const CameraRig := preload("res://scripts/camera_rig.gd")
const Player := preload("res://scripts/player.gd")
const Dummy := preload("res://scripts/dummy.gd")
const Hud := preload("res://scripts/hud.gd")
const Car := preload("res://scripts/car.gd")
const TouchControls := preload("res://scripts/touch_controls.gd")

const ENTER_DISTANCE: float = 4.5
const SOLID_MASK: int = 1 | 4 | 8

const STREET_LEN: float = 100.0
const STREET_W: float = 12.0
const SIDEWALK_W: float = 3.0

const GRASS := Color(0.33, 0.44, 0.27)
const ASPHALT := Color(0.21, 0.21, 0.24)
const SIDEWALK := Color(0.62, 0.59, 0.54)
const PAINT_YELLOW := Color(0.86, 0.74, 0.34)
const PAINT_WHITE := Color(0.85, 0.85, 0.82)

@onready var camera_rig: CameraRig = $CameraRig
@onready var hud: Hud = $HUD
@onready var vhs_layer: CanvasLayer = $VHS

var player: Player
var car: Car
var kills: int = 0


func _enter_tree() -> void:
	_setup_input()


func _ready() -> void:
	_build_environment()
	_build_ground_and_streets()
	_build_buildings()
	_build_trees()
	_spawn_dummies()
	player = Player.new()
	player.camera_rig = camera_rig
	player.position = Vector3(3.0, 0.0, 0.3)
	add_child(player)
	car = Car.new()
	car.position = Vector3(6.0, 0.0, 3.0)
	car.rotation.y = -PI * 0.5  # nose pointing +X along street A
	add_child(car)
	camera_rig.set_target(player, true)
	_add_touch_controls()
	hud.set_kills(kills)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("restart"):
		get_tree().reload_current_scene()
	elif event.is_action_pressed("toggle_vhs"):
		vhs_layer.visible = not vhs_layer.visible
		hud.set_overlay_visible(vhs_layer.visible)
	elif event.is_action_pressed("interact"):
		_toggle_car()


# --- Car enter / exit ---------------------------------------------------

func _toggle_car() -> void:
	if car.driving:
		car.driving = false
		player.global_position = _exit_spot()
		player.visible = true
		player.process_mode = Node.PROCESS_MODE_INHERIT
		camera_rig.set_target(player)
	elif player.global_position.distance_to(car.global_position) < ENTER_DISTANCE:
		car.driving = true
		player.visible = false
		player.process_mode = Node.PROCESS_MODE_DISABLED  # also removes its collider
		camera_rig.set_target(car)


## Driver door (left side); falls back to the right side or behind if blocked.
func _exit_spot() -> Vector3:
	var space := get_world_3d().direct_space_state
	for local: Vector3 in [Vector3(-1.9, 0.0, 0.0), Vector3(1.9, 0.0, 0.0), Vector3(0.0, 0.0, 3.2)]:
		var p: Vector3 = car.global_transform * local
		p.y = 0.0
		var q := PhysicsPointQueryParameters3D.new()
		q.position = p + Vector3(0.0, 1.0, 0.0)
		q.collision_mask = SOLID_MASK
		if space.intersect_point(q).is_empty():
			return p
	return car.global_position + Vector3(0.0, 0.0, 3.2)


func _add_touch_controls() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 110  # above the VHS filter so the controls stay crisp
	add_child(layer)
	var touch: TouchControls = TouchControls.new()
	touch.player = player
	touch.touch_detected.connect(_on_touch_detected)
	layer.add_child(touch)


func _on_touch_detected() -> void:
	player.touch_mode = true
	hud.set_hint("LEFT: move / drive   RIGHT: aim + fire   CAR: enter / exit")


func _spawn_dummies() -> void:
	var spots: Array[Vector3] = [
		Vector3(-14.0, 0.0, -3.0), Vector3(3.5, 0.0, 20.0), Vector3(-3.0, 0.0, -24.0),
		Vector3(22.0, 0.0, 4.0), Vector3(-34.0, 0.0, 2.5),
	]
	var colors: Array[Color] = [
		Color(0.85, 0.65, 0.25), Color(0.35, 0.65, 0.75), Color(0.70, 0.45, 0.80),
		Color(0.55, 0.75, 0.40), Color(0.90, 0.50, 0.35),
	]
	for i: int in spots.size():
		var d: Dummy = Dummy.new()
		d.body_color = colors[i]
		d.position = spots[i]
		d.rotation.y = randf() * TAU
		d.killed.connect(_on_dummy_killed)
		add_child(d)


func _on_dummy_killed() -> void:
	kills += 1
	hud.set_kills(kills)


# --- Input --------------------------------------------------------------

func _setup_input() -> void:
	_add_keys("move_up", [KEY_W, KEY_UP])
	_add_keys("move_down", [KEY_S, KEY_DOWN])
	_add_keys("move_left", [KEY_A, KEY_LEFT])
	_add_keys("move_right", [KEY_D, KEY_RIGHT])
	_add_keys("shoot", [KEY_SPACE])
	_add_keys("interact", [KEY_F])
	_add_keys("toggle_vhs", [KEY_F1])
	_add_keys("restart", [KEY_R])
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	InputMap.action_add_event("shoot", click)


func _add_keys(action: StringName, keys: Array[Key]) -> void:
	if InputMap.has_action(action):
		InputMap.erase_action(action)
	InputMap.add_action(action)
	for k: Key in keys:
		var ev := InputEventKey.new()
		ev.physical_keycode = k
		InputMap.action_add_event(action, ev)


# --- World --------------------------------------------------------------

func _build_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.38, 0.30, 0.42)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.62, 0.55, 0.70)
	env.ambient_light_energy = 0.6
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.glow_enabled = true
	env.glow_intensity = 0.5
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)

	var sun := DirectionalLight3D.new()
	sun.light_color = Color(1.0, 0.78, 0.56)
	sun.light_energy = 1.3
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 120.0
	sun.rotation_degrees = Vector3(-40.0, -65.0, 0.0)
	add_child(sun)


func _build_ground_and_streets() -> void:
	# Ground: big flat collider with grass on top.
	Util.static_box(self, Vector3(220.0, 1.0, 220.0), Vector3(0.0, -0.5, 0.0), GRASS)

	var half_w: float = STREET_W * 0.5
	var sw_mid: float = half_w + SIDEWALK_W * 0.5
	var half_len: float = STREET_LEN * 0.5
	var seg_len: float = half_len - half_w
	var seg_mid: float = half_w + seg_len * 0.5

	# Street A along X (full length), street B along Z split around the crossing.
	Util.box(self, Vector3(STREET_LEN, 0.04, STREET_W), Vector3(0.0, 0.02, 0.0), ASPHALT)
	for s: float in [-1.0, 1.0]:
		Util.box(self, Vector3(STREET_W, 0.04, seg_len), Vector3(0.0, 0.02, s * seg_mid), ASPHALT)

	# Sidewalks (visual only, slightly raised), cut around the intersection.
	var walk_len: float = half_len - half_w - SIDEWALK_W
	var walk_mid: float = half_w + SIDEWALK_W + walk_len * 0.5
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			Util.box(self, Vector3(walk_len, 0.15, SIDEWALK_W), Vector3(sx * walk_mid, 0.075, sz * sw_mid), SIDEWALK)
			Util.box(self, Vector3(SIDEWALK_W, 0.15, walk_len), Vector3(sx * sw_mid, 0.075, sz * walk_mid), SIDEWALK)
			Util.box(self, Vector3(SIDEWALK_W, 0.15, SIDEWALK_W), Vector3(sx * sw_mid, 0.075, sz * sw_mid), SIDEWALK)

	# Dashed center lines.
	var i: int = -24
	while i <= 24:
		var p: float = float(i) * 2.0
		if absf(p) > half_w + 3.0:
			Util.box(self, Vector3(2.0, 0.02, 0.18), Vector3(p, 0.05, 0.0), PAINT_YELLOW)
			Util.box(self, Vector3(0.18, 0.02, 2.0), Vector3(0.0, 0.05, p), PAINT_YELLOW)
		i += 2

	# Crosswalk stripes on all four sides of the crossing.
	var cw: float = half_w + 1.5
	var k: int = -5
	while k <= 5:
		var o: float = float(k)
		for s: float in [-1.0, 1.0]:
			Util.box(self, Vector3(2.2, 0.02, 0.5), Vector3(s * cw, 0.05, o), PAINT_WHITE)
			Util.box(self, Vector3(0.5, 0.02, 2.2), Vector3(o, 0.05, s * cw), PAINT_WHITE)
		k += 1


func _build_buildings() -> void:
	# center (x, z), size (width, height, depth), color
	_building(Vector2(-18.0, -18.0), Vector3(12.0, 8.0, 10.0), Color(0.55, 0.36, 0.31))
	_building(Vector2(-34.0, -16.0), Vector3(10.0, 11.0, 8.0), Color(0.42, 0.46, 0.54))
	_building(Vector2(18.0, -17.0), Vector3(10.0, 6.0, 10.0), Color(0.70, 0.64, 0.53))
	_building(Vector2(32.0, -20.0), Vector3(12.0, 12.0, 12.0), Color(0.36, 0.48, 0.48))
	_building(Vector2(-17.0, 18.0), Vector3(10.0, 9.0, 10.0), Color(0.68, 0.58, 0.46))
	_building(Vector2(-32.0, 20.0), Vector3(12.0, 5.0, 12.0), Color(0.50, 0.40, 0.48))
	_building(Vector2(19.0, 19.0), Vector3(12.0, 7.0, 10.0), Color(0.48, 0.50, 0.42))
	_building(Vector2(34.0, 16.0), Vector3(8.0, 10.0, 8.0), Color(0.60, 0.44, 0.36))


func _building(center: Vector2, size: Vector3, color: Color) -> void:
	var b: StaticBody3D = Util.static_box(self, size, Vector3(center.x, size.y * 0.5, center.y), color)
	# Roof trim and a darker roof cap for a bit of readability from above.
	Util.box(b, Vector3(size.x + 0.3, 0.3, size.z + 0.3), Vector3(0.0, size.y * 0.5, 0.0), color.darkened(0.25))
	Util.box(b, Vector3(size.x - 1.0, 0.05, size.z - 1.0), Vector3(0.0, size.y * 0.5 + 0.16, 0.0), color.darkened(0.45))


func _build_trees() -> void:
	var spots: Array[Vector3] = [
		Vector3(-12.0, 0.0, -40.0), Vector3(14.0, 0.0, 40.0), Vector3(42.0, 0.0, -8.0),
		Vector3(-42.0, 0.0, 10.0), Vector3(-10.0, 0.0, 32.0), Vector3(28.0, 0.0, -34.0),
		Vector3(12.0, 0.0, -42.0), Vector3(40.0, 0.0, 30.0),
	]
	for p: Vector3 in spots:
		var tree := StaticBody3D.new()
		tree.position = p
		tree.collision_mask = 0
		var shape := CollisionShape3D.new()
		var cyl := CylinderShape3D.new()
		cyl.radius = 0.35
		cyl.height = 3.0
		shape.shape = cyl
		shape.position.y = 1.5
		tree.add_child(shape)
		Util.cylinder(tree, 0.3, 3.0, Vector3(0.0, 1.5, 0.0), Color(0.40, 0.28, 0.20))
		Util.sphere(tree, 1.8, Vector3(0.0, 3.8, 0.0), Color(0.30, 0.50, 0.28))
		add_child(tree)
