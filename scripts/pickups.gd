extends Node3D
## Weapons (pistol, SMG, shotgun, grenades, banana peels) and med kits lying around.
## Online, the room server spawns them and decides who grabbed one first (relay/src/index.js);
## solo, this node spawns them itself with the same rules. Items sit on SPOTS by index,
## so the server only has to send a spot number.

const Util := preload("res://scripts/mesh_util.gd")

## Must match SPOT_COUNT in relay/src/index.js.
const SPOTS: Array[Vector3] = [
	# Street A (along X), both lanes
	Vector3(12.0, 0.0, 2.5), Vector3(20.0, 0.0, -2.5), Vector3(32.0, 0.0, 2.5), Vector3(42.0, 0.0, -2.5),
	Vector3(-11.0, 0.0, 2.5), Vector3(-20.0, 0.0, -1.0), Vector3(-32.0, 0.0, -2.5), Vector3(-42.0, 0.0, 2.5),
	# Street B (along Z), both lanes
	Vector3(-2.5, 0.0, 10.0), Vector3(2.5, 0.0, 22.0), Vector3(-2.5, 0.0, 28.0), Vector3(2.5, 0.0, 42.0),
	Vector3(2.5, 0.0, -10.0), Vector3(-2.5, 0.0, -20.0), Vector3(2.5, 0.0, -28.0), Vector3(-2.5, 0.0, -42.0),
	# Sidewalks along street A
	Vector3(16.0, 0.0, 7.5), Vector3(-16.0, 0.0, 7.5), Vector3(16.0, 0.0, -7.5), Vector3(-16.0, 0.0, -7.5),
	Vector3(36.0, 0.0, 7.5), Vector3(-36.0, 0.0, 7.5), Vector3(36.0, 0.0, -7.5), Vector3(-36.0, 0.0, -7.5),
	# Sidewalks along street B
	Vector3(7.5, 0.0, 16.0), Vector3(-7.5, 0.0, 16.0), Vector3(7.5, 0.0, -16.0), Vector3(-7.5, 0.0, -16.0),
	Vector3(7.5, 0.0, 36.0), Vector3(-7.5, 0.0, 36.0), Vector3(7.5, 0.0, -36.0), Vector3(-7.5, 0.0, -36.0),
]
## Must match MAX_WEAPONS / MAX_MEDS / WEAPON_TYPES in relay/src/index.js.
const MAX_WEAPONS: int = 5
const MAX_MEDS: int = 2
const WEAPON_TYPES: Array[String] = ["gun", "gun", "smg", "shotgun", "nade", "banana"]
const TYPES: Array[String] = ["gun", "smg", "shotgun", "nade", "banana", "med"]
const SPAWN_EVERY: float = 6.0
const PICKUP_RADIUS: float = 1.4

## True when this game spawns items itself (solo, or after losing the connection).
var local_spawning: bool = false

var _items: Dictionary = {}  # id -> {"type", "spot", "node"}
var _next_local_id: int = 1
var _timer: float = 0.0
var _t: float = 0.0


func _process(delta: float) -> void:
	_t += delta
	for id: Variant in _items:
		var item: Dictionary = _items[id]
		var node: Node3D = item["node"]
		node.rotation.y = _t * 2.0
		node.position.y = 1.0 + sin(_t * 3.0 + float(item["spot"])) * 0.15
	if local_spawning:
		_timer += delta
		if _timer >= SPAWN_EVERY:
			_timer = 0.0
			_restock(false)


func start_local() -> void:
	local_spawning = true
	_timer = 0.0
	_restock(true)


## Replace everything with the server's list ([{id, type, spot}, ...]).
func set_items(list: Array) -> void:
	local_spawning = false
	for id: Variant in _items.keys():
		remove_item(int(id))
	for entry: Variant in list:
		var d: Dictionary = entry
		add_item(int(d.get("id", 0)), str(d.get("type", "")), int(d.get("spot", 0)))


func add_item(id: int, type: String, spot: int) -> void:
	if _items.has(id) or spot < 0 or spot >= SPOTS.size() or not TYPES.has(type):
		return
	var root := Node3D.new()
	add_child(root)
	root.global_position = SPOTS[spot]
	var node := Node3D.new()
	node.scale = Vector3.ONE * 1.9
	root.add_child(node)
	if type == "gun":
		Util.box(node, Vector3(0.18, 0.26, 0.7), Vector3(0.0, 0.0, -0.05), Color(0.12, 0.12, 0.13))
		Util.box(node, Vector3(0.16, 0.42, 0.18), Vector3(0.0, -0.25, 0.2), Color(0.30, 0.22, 0.16))
		_glow(root, Color(1.0, 0.8, 0.25))
	elif type == "smg":
		Util.box(node, Vector3(0.2, 0.3, 0.9), Vector3(0.0, 0.0, -0.1), Color(0.18, 0.2, 0.24))
		Util.box(node, Vector3(0.14, 0.45, 0.14), Vector3(0.0, -0.3, -0.05), Color(0.1, 0.1, 0.12))
		Util.box(node, Vector3(0.14, 0.35, 0.16), Vector3(0.0, -0.22, 0.3), Color(0.1, 0.1, 0.12))
		_glow(root, Color(0.3, 0.8, 1.0))
	elif type == "shotgun":
		Util.box(node, Vector3(0.16, 0.18, 1.3), Vector3(0.0, 0.05, -0.2), Color(0.2, 0.2, 0.22))
		Util.box(node, Vector3(0.18, 0.34, 0.5), Vector3(0.0, -0.1, 0.55), Color(0.45, 0.28, 0.14))
		_glow(root, Color(1.0, 0.45, 0.2))
	elif type == "nade":
		Util.sphere(node, 0.28, Vector3.ZERO, Color(0.25, 0.4, 0.18))
		Util.box(node, Vector3(0.12, 0.16, 0.12), Vector3(0.0, 0.3, 0.0), Color(0.6, 0.6, 0.6))
		Util.box(node, Vector3(0.05, 0.05, 0.25), Vector3(0.1, 0.32, 0.0), Color(0.75, 0.75, 0.75))
		_glow(root, Color(0.5, 0.9, 0.2))
	elif type == "banana":
		for i: int in 5:
			var a: float = -0.9 + 0.45 * float(i)
			Util.box(node, Vector3(0.16, 0.16, 0.2), Vector3(sin(a) * 0.4, -cos(a) * 0.3 + 0.15, 0.0), Color(1.0, 0.85, 0.15))
		_glow(root, Color(1.0, 0.95, 0.3))
	else:
		Util.box(node, Vector3(0.7, 0.5, 0.5), Vector3.ZERO, Color(0.95, 0.95, 0.92))
		Util.box(node, Vector3(0.44, 0.13, 0.52), Vector3.ZERO, Color(0.9, 0.1, 0.1), 1.5)
		Util.box(node, Vector3(0.13, 0.4, 0.52), Vector3.ZERO, Color(0.9, 0.1, 0.1), 1.5)
		_glow(root, Color(0.3, 1.0, 0.45))
	_items[id] = {"type": type, "spot": spot, "node": node, "root": root}


func remove_item(id: int) -> void:
	if not _items.has(id):
		return
	var item: Dictionary = _items[id]
	var root: Node3D = item["root"]
	root.queue_free()
	_items.erase(id)


## Closest item within reach of pos that `wants` accepts, as {id, type}, or {} if none.
func item_near(pos: Vector3, wants: Callable) -> Dictionary:
	for id: Variant in _items:
		var item: Dictionary = _items[id]
		var spot: Vector3 = SPOTS[int(item["spot"])]
		if Vector2(pos.x - spot.x, pos.z - spot.z).length() <= PICKUP_RADIUS and bool(wants.call(str(item["type"]))):
			return {"id": int(id), "type": str(item["type"])}
	return {}


func _restock(seed_all: bool) -> void:
	while true:
		var weapons: int = 0
		var meds: int = 0
		var used: Dictionary = {}
		for id: Variant in _items:
			var item: Dictionary = _items[id]
			used[int(item["spot"])] = true
			if item["type"] == "med":
				meds += 1
			else:
				weapons += 1
		var type: String = ""
		if weapons < MAX_WEAPONS:
			type = WEAPON_TYPES[randi() % WEAPON_TYPES.size()]
		elif meds < MAX_MEDS:
			type = "med"
		if type == "":
			return
		var free: Array[int] = []
		for i: int in SPOTS.size():
			if not used.has(i):
				free.append(i)
		if free.is_empty():
			return
		add_item(_next_local_id, type, free[randi() % free.size()])
		_next_local_id += 1
		if not seed_all:
			return


## Soft coloured ring on the ground so items are easy to spot from above.
func _glow(parent: Node3D, color: Color) -> void:
	var ring := MeshInstance3D.new()
	var m := CylinderMesh.new()
	m.top_radius = 1.1
	m.bottom_radius = 1.1
	m.height = 0.03
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(color.r, color.g, color.b, 0.6)
	m.material = mat
	ring.mesh = m
	ring.position.y = 0.06
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(ring)
	if OS.has_feature("web_android") or OS.has_feature("web_ios"):
		return  # no extra lights on phones (performance)
	var light := OmniLight3D.new()
	light.light_color = color
	light.light_energy = 2.2
	light.omni_range = 3.5
	light.position.y = 1.0
	parent.add_child(light)
