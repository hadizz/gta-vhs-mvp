extends Node3D
## Grenades, banana peels and explosions.
## Every screen plays these the same way from the same messages, and each game then decides
## only for itself: whether its own player got hurt, slipped, or broke something (main.gd).

## An explosion went off. `by` is the player id who caused it ("" = nobody in particular).
signal exploded(pos: Vector3, radius: float, by: String)

const Car := preload("res://scripts/car.gd")

const GRENADE_FLIGHT: float = 0.8
const GRENADE_FUSE: float = 0.5
const GRENADE_RADIUS: float = 4.5
const PEEL_LIFETIME: float = 40.0
## Your own fresh peel can't trip you right away (you drop it at your feet).
const PEEL_SAFE_FOR_OWNER: float = 1.5

var _peels: Dictionary = {}  # id -> {"node", "pos", "by", "born"}
var _t: float = 0.0


func _process(delta: float) -> void:
	_t += delta
	for id: Variant in _peels.keys():
		var p: Dictionary = _peels[id]
		if _t - float(p["born"]) > PEEL_LIFETIME:
			remove_peel(str(id))


# --- Grenades -----------------------------------------------------------

func throw_grenade(from: Vector3, target: Vector3, by: String) -> void:
	var g := MeshInstance3D.new()
	var mesh := SphereMesh.new()
	mesh.radius = 0.22
	mesh.height = 0.44
	mesh.radial_segments = 8
	mesh.rings = 4
	g.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.25, 0.4, 0.18)
	g.material_override = mat
	add_child(g)
	g.global_position = from
	var land := Vector3(target.x, 0.22, target.z)
	var top: float = maxf(from.y, 0.5) + 3.0
	var t := g.create_tween()
	t.set_parallel(true)
	t.tween_property(g, "global_position:x", land.x, GRENADE_FLIGHT)
	t.tween_property(g, "global_position:z", land.z, GRENADE_FLIGHT)
	t.tween_property(g, "global_position:y", top, GRENADE_FLIGHT * 0.5).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	t.tween_property(g, "global_position:y", land.y, GRENADE_FLIGHT * 0.5).set_delay(GRENADE_FLIGHT * 0.5) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	t.tween_property(g, "rotation", Vector3(9.0, 4.0, 0.0), GRENADE_FLIGHT)
	# Blink red on the ground, then boom.
	t.chain().tween_callback(func() -> void: mat.albedo_color = Color(1.0, 0.15, 0.1))
	t.chain().tween_interval(GRENADE_FUSE * 0.5)
	t.chain().tween_callback(func() -> void: mat.albedo_color = Color(0.25, 0.4, 0.18))
	t.chain().tween_interval(GRENADE_FUSE * 0.5)
	t.chain().tween_callback(func() -> void:
		explode(land, GRENADE_RADIUS, by)
		g.queue_free())


func explode(pos: Vector3, radius: float, by: String) -> void:
	Car.spawn_explosion(self, Vector3(pos.x, 0.8, pos.z))
	exploded.emit(Vector3(pos.x, 0.0, pos.z), radius, by)


# --- Banana peels -------------------------------------------------------

func add_peel(id: String, pos: Vector3, by: String) -> void:
	if _peels.has(id):
		return
	var root := Node3D.new()
	add_child(root)
	root.global_position = Vector3(pos.x, 0.0, pos.z)
	root.rotation.y = randf() * TAU
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.85, 0.15)
	mat.emission_enabled = true
	mat.emission = Color(0.6, 0.45, 0.0)
	# Peel: a little centre and three flaps lying on the road.
	for i: int in 4:
		var flap := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.18, 0.06, 0.55) if i > 0 else Vector3(0.22, 0.14, 0.22)
		flap.mesh = box
		flap.material_override = mat
		if i > 0:
			flap.rotation.y = TAU * float(i) / 3.0
			flap.position = Vector3(sin(flap.rotation.y), 0.0, cos(flap.rotation.y)) * 0.28
		flap.position.y = 0.05
		root.add_child(flap)
	root.scale = Vector3.ONE * 1.4
	_peels[id] = {"node": root, "pos": root.global_position, "by": by, "born": _t}


func remove_peel(id: String) -> void:
	if not _peels.has(id):
		return
	var node: Node3D = _peels[id]["node"]
	node.queue_free()
	_peels.erase(id)


## Peel under `pos` (within `radius`) that can trip `who`; "" if none.
func peel_at(pos: Vector3, radius: float, who: String) -> String:
	for id: Variant in _peels:
		var p: Dictionary = _peels[id]
		if str(p["by"]) == who and _t - float(p["born"]) < PEEL_SAFE_FOR_OWNER:
			continue
		var pp: Vector3 = p["pos"]
		if Vector2(pos.x - pp.x, pos.z - pp.z).length() <= radius:
			return str(id)
	return ""


func peel_owner(id: String) -> String:
	return str(_peels[id]["by"]) if _peels.has(id) else ""
