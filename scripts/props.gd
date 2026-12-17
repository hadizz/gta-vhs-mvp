extends Node3D
## Breakable things around the streets: crates, red barrels (they explode), bins, hydrants,
## street lamps and trees. Bullets wear them down, a fast car smashes through them, and an
## explosion breaks everything close to it. Broken props come back after a while.
##
## Every game builds the same list in the same order, so a prop is just an index on the
## network. Whoever breaks one with a bullet or a car tells the others ("prop" message);
## explosions break props on every screen by themselves, so chain reactions need no messages.

## A prop broke. by_me: broken by this game's player (bullet or car), so tell the others.
## A barrel also asks main.gd for an explosion.
signal broken(index: int, by_me: bool, explodes: bool, pos: Vector3)

const Util := preload("res://scripts/mesh_util.gd")
const RESPAWN_TIME: float = 45.0
const BARREL_RADIUS: float = 4.5

## [kind, x, z]
const LIST: Array = [
	["barrel", 10.5, -11.0], ["barrel", -10.5, 11.0], ["barrel", 26.0, 10.5], ["barrel", -26.0, -10.5],
	["barrel", 10.5, 27.0], ["barrel", -10.5, -27.0],
	["crate", 11.5, -13.0], ["crate", -11.5, 13.0], ["crate", 28.0, -11.0], ["crate", -28.0, 11.0],
	["crate", 11.0, 25.0], ["crate", -11.0, -25.0], ["crate", 40.0, 11.0], ["crate", -40.0, -11.0],
	["crate", 12.6, -11.4], ["crate", -12.6, 11.4],
	["bin", 14.0, 8.8], ["bin", -14.0, -8.8], ["bin", 8.8, -30.0], ["bin", -8.8, 30.0],
	["hydrant", 20.0, -8.8], ["hydrant", -20.0, 8.8], ["hydrant", 8.8, 20.0], ["hydrant", -8.8, -20.0],
	["lamp", 30.0, 8.8], ["lamp", -30.0, -8.8], ["lamp", 8.8, -40.0], ["lamp", -8.8, 40.0],
	["lamp", -40.0, 8.8], ["lamp", 40.0, -8.8],
	["tree", -12.0, -40.0], ["tree", 14.0, 40.0], ["tree", 42.0, -8.0], ["tree", -42.0, 10.0],
	["tree", -10.0, 32.0], ["tree", 28.0, -34.0], ["tree", 12.0, -42.0], ["tree", 40.0, 30.0],
]
const HP: Dictionary = {"barrel": 1, "crate": 2, "bin": 2, "hydrant": 3, "lamp": 3, "tree": 4}

var props: Array[Prop] = []


func _ready() -> void:
	for i: int in LIST.size():
		var def: Array = LIST[i]
		var p := Prop.new()
		p.index = i
		p.kind = def[0]
		p.position = Vector3(def[1], 0.0, def[2])
		p.rotation.y = float(i) * 0.7
		p.manager = self
		add_child(p)
		props.append(p)


## Break prop i without telling anyone (message from another player, or an explosion).
func break_silent(i: int) -> void:
	if i >= 0 and i < props.size():
		props[i].shatter(false)


## Explosion at pos: break every prop within radius (same result on every screen).
func blast(pos: Vector3, radius: float) -> void:
	for p: Prop in props:
		if not p.is_broken and Vector2(p.position.x - pos.x, p.position.z - pos.z).length() <= radius + 0.6:
			p.shatter(false)


func _on_prop_broken(p: Prop, by_me: bool) -> void:
	broken.emit(p.index, by_me, p.kind == "barrel", p.global_position)


class Prop extends StaticBody3D:
	var index: int = 0
	var kind: String = "crate"
	var manager: Node
	var is_broken: bool = false
	var _hp: int = 1
	var _vis: Node3D
	var _shape: CollisionShape3D

	func _ready() -> void:
		add_to_group("prop")
		collision_layer = 1
		collision_mask = 0
		_hp = int(HP[kind])
		_shape = CollisionShape3D.new()
		add_child(_shape)
		_vis = Node3D.new()
		add_child(_vis)
		match kind:
			"barrel":
				_set_shape_cyl(0.5, 1.2)
				Util.cylinder(_vis, 0.45, 1.15, Vector3(0, 0.58, 0), Color(0.78, 0.12, 0.1))
				Util.cylinder(_vis, 0.47, 0.12, Vector3(0, 0.85, 0), Color(0.95, 0.8, 0.15))
				Util.cylinder(_vis, 0.47, 0.12, Vector3(0, 0.3, 0), Color(0.95, 0.8, 0.15))
			"crate":
				_set_shape_box(Vector3(1.2, 1.2, 1.2))
				Util.box(_vis, Vector3(1.2, 1.2, 1.2), Vector3(0, 0.6, 0), Color(0.58, 0.42, 0.24))
				Util.box(_vis, Vector3(1.24, 0.14, 1.24), Vector3(0, 1.0, 0), Color(0.42, 0.29, 0.16))
				Util.box(_vis, Vector3(1.24, 0.14, 1.24), Vector3(0, 0.2, 0), Color(0.42, 0.29, 0.16))
			"bin":
				_set_shape_cyl(0.42, 1.0)
				Util.cylinder(_vis, 0.4, 0.95, Vector3(0, 0.48, 0), Color(0.22, 0.42, 0.28))
				Util.cylinder(_vis, 0.44, 0.08, Vector3(0, 0.98, 0), Color(0.16, 0.3, 0.2))
			"hydrant":
				_set_shape_cyl(0.3, 0.9)
				Util.cylinder(_vis, 0.22, 0.8, Vector3(0, 0.4, 0), Color(0.85, 0.15, 0.12))
				Util.sphere(_vis, 0.24, Vector3(0, 0.82, 0), Color(0.85, 0.15, 0.12))
				Util.box(_vis, Vector3(0.6, 0.14, 0.14), Vector3(0, 0.55, 0), Color(0.75, 0.12, 0.1))
			"lamp":
				_set_shape_cyl(0.2, 4.0)
				Util.cylinder(_vis, 0.1, 4.2, Vector3(0, 2.1, 0), Color(0.25, 0.25, 0.28))
				Util.box(_vis, Vector3(0.9, 0.12, 0.3), Vector3(0.35, 4.2, 0), Color(0.25, 0.25, 0.28))
				Util.box(_vis, Vector3(0.4, 0.1, 0.24), Vector3(0.6, 4.12, 0), Color(1.0, 0.92, 0.6), 3.0)
			"tree":
				_set_shape_cyl(0.35, 3.0)
				Util.cylinder(_vis, 0.3, 3.0, Vector3(0.0, 1.5, 0.0), Color(0.40, 0.28, 0.20))
				Util.sphere(_vis, 1.8, Vector3(0.0, 3.8, 0.0), Color(0.30, 0.50, 0.28))

	# Bullets fly at chest height, so short props get a hit box at least 1.8 m tall.
	func _set_shape_box(size: Vector3) -> void:
		size.y = maxf(size.y, 1.8)
		var b := BoxShape3D.new()
		b.size = size
		_shape.shape = b
		_shape.position.y = size.y * 0.5

	func _set_shape_cyl(r: float, h: float) -> void:
		h = maxf(h, 1.8)
		var c := CylinderShape3D.new()
		c.radius = r
		c.height = h
		_shape.shape = c
		_shape.position.y = h * 0.5

	## Bullet hit (this game's player shot it).
	func hit(_dir: Vector3) -> void:
		if is_broken:
			return
		_hp -= 1
		if _hp <= 0:
			shatter(true)
		else:
			var t := create_tween()
			t.tween_property(_vis, "rotation:z", 0.12, 0.05)
			t.tween_property(_vis, "rotation:z", -0.08, 0.06)
			t.tween_property(_vis, "rotation:z", 0.0, 0.05)

	## A fast car drove into it (this game's player drives).
	func smash() -> void:
		if not is_broken:
			shatter(true)

	func shatter(by_me: bool) -> void:
		if is_broken:
			return
		is_broken = true
		_shape.disabled = true
		_vis.visible = false
		_spawn_pieces()
		manager.call("_on_prop_broken", self, by_me)
		get_tree().create_timer(RESPAWN_TIME).timeout.connect(_restore)

	func _restore() -> void:
		is_broken = false
		_hp = int(HP[kind])
		_shape.disabled = false
		_vis.visible = true
		_vis.scale = Vector3.ONE * 0.05
		create_tween().tween_property(_vis, "scale", Vector3.ONE, 0.4).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

	func _spawn_pieces() -> void:
		var color: Color = {"barrel": Color(0.78, 0.12, 0.1), "crate": Color(0.58, 0.42, 0.24),
			"bin": Color(0.22, 0.42, 0.28), "hydrant": Color(0.85, 0.15, 0.12),
			"lamp": Color(0.3, 0.3, 0.33), "tree": Color(0.30, 0.50, 0.28)}[kind]
		var root := Node3D.new()
		get_parent().add_child(root)
		root.global_position = global_position + Vector3(0, 0.6, 0)
		var t := root.create_tween()
		t.set_parallel(true)
		var mat := StandardMaterial3D.new()
		mat.albedo_color = color
		var box := BoxMesh.new()
		box.size = Vector3(0.35, 0.25, 0.35)
		for i: int in 7:
			var piece := MeshInstance3D.new()
			piece.mesh = box
			piece.material_override = mat
			piece.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			root.add_child(piece)
			var ang: float = TAU * float(i) / 7.0
			var out := Vector3(cos(ang), 0.0, sin(ang)) * randf_range(1.2, 2.6)
			var dur: float = randf_range(0.45, 0.7)
			t.tween_property(piece, "position:x", out.x, dur)
			t.tween_property(piece, "position:z", out.z, dur)
			t.tween_property(piece, "position:y", randf_range(0.8, 1.8), dur * 0.4).set_ease(Tween.EASE_OUT)
			t.tween_property(piece, "position:y", -0.5, dur * 0.6).set_delay(dur * 0.4).set_ease(Tween.EASE_IN)
			t.tween_property(piece, "rotation", Vector3(randf_range(-6, 6), randf_range(-6, 6), 0), dur)
		t.chain().tween_interval(0.3)
		t.chain().tween_callback(root.queue_free)
