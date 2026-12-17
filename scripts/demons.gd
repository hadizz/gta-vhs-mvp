extends Node3D
## Demons come in waves from the edges of the map and chase the closest player. Every third
## wave brings a BOSS: big, tough, throws fireballs and slams the ground.
##
## One game runs the demons (the host: solo, or the lowest player slot online). It moves them,
## applies damage, decides attacks and sends the positions ~10 times a second ("dm"). The other
## games only show them; their bullets ask the host for damage ("dd").

## Host: a demon or fireball hit player `target` for `dmg` hearts.
signal attack(target: String, dmg: int, dir: Vector3)
## Host: demon died. `by` = player who finished it.
signal killed(id: int, by: String, boss: bool)
## Host: message for the network (main.gd sends it).
signal outgoing(msg: Dictionary)
## Non-host: a local bullet / car hit a demon; ask the host to apply it.
signal damage_request(id: int, dmg: int)
## Big centre message (waves, boss).
signal announce(text: String)

const Util := preload("res://scripts/mesh_util.gd")

const MINION_HP: int = 3
const BOSS_HP: int = 40
const MINION_SPEED: float = 3.4
const BOSS_SPEED: float = 2.3
const FIRST_WAVE: float = 15.0
const WAVE_GAP: float = 10.0  # after a wave is cleared
const WAVE_MAX_TIME: float = 50.0  # next wave comes anyway after this
const SEND_EVERY: float = 0.1
const FIREBALL_SPEED: float = 13.0
const SPAWN_POINTS: Array[Vector3] = [
	Vector3(44, 0, 44), Vector3(-44, 0, 44), Vector3(44, 0, -44), Vector3(-44, 0, -44),
	Vector3(44, 0, 0), Vector3(-44, 0, 0), Vector3(0, 0, 44), Vector3(0, 0, -44),
]

## Set by main.gd every frame.
var is_host: bool = true
## Returns [{"id": String, "pos": Vector3}] for every player who can be attacked (host only).
var players_provider: Callable

var wave: int = 0
var _demons: Dictionary = {}  # id -> Demon
var _next_id: int = 1
var _wave_timer: float = FIRST_WAVE
var _wave_clock: float = 0.0
var _send_timer: float = 0.0
var _fireballs: Array[Dictionary] = []  # host: {"node", "dir", "age"}


func _physics_process(delta: float) -> void:
	_move_fireballs(delta)
	if not is_host:
		return
	_run_waves(delta)
	var targets: Array = players_provider.call() if players_provider.is_valid() else []
	for id: Variant in _demons:
		var d: Demon = _demons[id]
		if d.dead:
			continue
		d.think(delta, targets, self)
	_send_timer += delta
	if _send_timer >= SEND_EVERY:
		_send_timer = 0.0
		outgoing.emit({"t": "dm", "w": wave, "d": _snapshot()})


# --- Waves (host) -------------------------------------------------------

func _run_waves(delta: float) -> void:
	_wave_clock += delta
	var alive: int = alive_count()
	if alive == 0 and _wave_timer > WAVE_GAP and wave > 0:
		_wave_timer = WAVE_GAP  # cleared: next wave soon
	_wave_timer -= delta
	if _wave_timer <= 0.0 or (_wave_clock > WAVE_MAX_TIME and alive < 3):
		_start_wave()


func _start_wave() -> void:
	wave += 1
	_wave_timer = WAVE_MAX_TIME
	_wave_clock = 0.0
	var boss: bool = wave % 3 == 0
	var minions: int = 2 if boss else mini(2 + wave, 6)
	var start: int = randi() % SPAWN_POINTS.size()
	for i: int in minions:
		var p: Vector3 = SPAWN_POINTS[(start + i) % SPAWN_POINTS.size()]
		_spawn(_next_id, false, p + Vector3(randf_range(-2, 2), 0, randf_range(-2, 2)))
		_next_id += 1
	if boss:
		_spawn(_next_id, true, SPAWN_POINTS[(start + minions) % SPAWN_POINTS.size()])
		_next_id += 1
	var text: String = "BOSS FIGHT!" if boss else "WAVE %d · DEMONS!" % wave
	announce.emit(text)
	outgoing.emit({"t": "dmsg", "text": text})


func _spawn(id: int, boss: bool, pos: Vector3) -> Demon:
	var d := Demon.new()
	d.id = id
	d.boss = boss
	d.hp = BOSS_HP if boss else MINION_HP
	d.manager = self
	add_child(d)
	d.global_position = pos
	d.net_pos = pos
	_demons[id] = d
	return d


func alive_count() -> int:
	var n: int = 0
	for id: Variant in _demons:
		if not (_demons[id] as Demon).dead:
			n += 1
	return n


## Boss health 0..1, or -1 when no boss is alive.
func boss_health() -> float:
	for id: Variant in _demons:
		var d: Demon = _demons[id]
		if d.boss and not d.dead:
			return float(d.hp) / float(BOSS_HP)
	return -1.0


func demon_list() -> Array:
	var out: Array = []
	for id: Variant in _demons:
		var d: Demon = _demons[id]
		if not d.dead:
			out.append(d)
	return out


# --- Damage -------------------------------------------------------------

## Local bullet / car / explosion hit. by = local player id.
func hit_demon(d: Demon, dmg: int, by: String) -> void:
	if d.dead:
		return
	d.flash()
	if is_host:
		damage(d.id, dmg, by)
	else:
		damage_request.emit(d.id, dmg)


## Host: apply damage (from this game or a "dd" message).
func damage(id: int, dmg: int, by: String) -> void:
	var d: Demon = _demons.get(id)
	if d == null or d.dead:
		return
	d.hp -= dmg
	d.flash()
	if d.hp <= 0:
		_die(d)
		killed.emit(id, by, d.boss)


## Non-host: the host says this demon died.
func on_killed(id: int) -> void:
	var d: Demon = _demons.get(id)
	if d != null and not d.dead:
		_die(d)


func stun(d: Demon, seconds: float) -> void:
	d.stun = seconds
	d.slip_anim()


func _die(d: Demon) -> void:
	d.dead = true
	d.collision_layer = 0
	d.die_anim()
	get_tree().create_timer(1.2).timeout.connect(func() -> void:
		_demons.erase(d.id)
		d.queue_free())


# --- Network (non-host) -------------------------------------------------

func _snapshot() -> Array:
	var out: Array = []
	for id: Variant in _demons:
		var d: Demon = _demons[id]
		if d.dead:
			continue
		out.append([d.id, 1 if d.boss else 0, snappedf(d.global_position.x, 0.01),
			snappedf(d.global_position.z, 0.01), snappedf(d.rotation.y, 0.01), d.hp])
	return out


func apply_snapshot(w: int, list: Array) -> void:
	wave = w
	var seen: Dictionary = {}
	for entry: Variant in list:
		var e: Array = entry
		if e.size() < 6:
			continue
		var id: int = int(e[0])
		seen[id] = true
		var d: Demon = _demons.get(id)
		var pos := Vector3(float(e[2]), 0.0, float(e[3]))
		if d == null:
			d = _spawn(id, int(e[1]) == 1, pos)
		if d.dead:
			continue
		d.net_pos = pos
		d.net_yaw = float(e[4])
		d.hp = int(e[5])
		_next_id = maxi(_next_id, id + 1)
	for id: Variant in _demons.keys():
		var d: Demon = _demons[id]
		if not seen.has(id) and not d.dead:
			_die(d)


# --- Fireballs ----------------------------------------------------------

## Boss throws a fireball (every screen shows it; only the host checks hits).
func throw_fireball(from: Vector3, dir: Vector3) -> void:
	var node := MeshInstance3D.new()
	var mesh := SphereMesh.new()
	mesh.radius = 0.45
	mesh.height = 0.9
	mesh.radial_segments = 10
	mesh.rings = 5
	node.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.4, 0.05)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.35, 0.0)
	mat.emission_energy_multiplier = 3.0
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	node.material_override = mat
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	node.global_position = from
	_fireballs.append({"node": node, "dir": dir, "age": 0.0})


func _move_fireballs(delta: float) -> void:
	var targets: Array = []
	if is_host and players_provider.is_valid():
		targets = players_provider.call()
	for i: int in range(_fireballs.size() - 1, -1, -1):
		var f: Dictionary = _fireballs[i]
		var node: Node3D = f["node"]
		var dir: Vector3 = f["dir"]
		f["age"] = float(f["age"]) + delta
		node.global_position += dir * FIREBALL_SPEED * delta
		node.rotation.y += delta * 8.0
		var done: bool = float(f["age"]) > 2.2
		if is_host and not done:
			for t: Variant in targets:
				var tp: Vector3 = t["pos"]
				if Vector2(tp.x - node.global_position.x, tp.z - node.global_position.z).length() < 1.1:
					attack.emit(str(t["id"]), 1, dir)
					done = true
					break
		if done:
			node.queue_free()
			_fireballs.remove_at(i)


class Demon extends CharacterBody3D:
	var id: int = 0
	var boss: bool = false
	var hp: int = 3
	var dead: bool = false
	var stun: float = 0.0
	var manager: Node
	var net_pos: Vector3 = Vector3.ZERO
	var net_yaw: float = 0.0
	var _vis: Node3D
	var _mats: Array[StandardMaterial3D] = []
	var _bob: float = 0.0
	var _attack_cd: float = 1.0
	var _fire_cd: float = 2.5

	func _ready() -> void:
		add_to_group("hittable")
		add_to_group("demon")
		motion_mode = CharacterBody3D.MOTION_MODE_FLOATING
		collision_layer = 8
		collision_mask = 1
		var shape := CollisionShape3D.new()
		var cap := CapsuleShape3D.new()
		cap.radius = 0.5
		cap.height = 1.9
		shape.shape = cap
		shape.position.y = 0.95
		add_child(shape)
		_vis = Node3D.new()
		add_child(_vis)
		var skin := Color(0.55, 0.08, 0.1) if not boss else Color(0.25, 0.06, 0.22)
		var horn := Color(0.92, 0.88, 0.78)
		_mats.append(Util.capsule(_vis, 0.45, 1.5, Vector3(0, 0.85, 0), skin).mesh.surface_get_material(0))
		_mats.append(Util.sphere(_vis, 0.36, Vector3(0, 1.8, 0), skin.lightened(0.1)).mesh.surface_get_material(0))
		for sx: float in [-1.0, 1.0]:
			var h: MeshInstance3D = Util.box(_vis, Vector3(0.1, 0.42, 0.1), Vector3(sx * 0.22, 2.15, 0), horn)
			h.rotation.z = -sx * 0.45
			Util.box(_vis, Vector3(0.1, 0.08, 0.05), Vector3(sx * 0.13, 1.85, -0.33), Color(1.0, 0.9, 0.1), 4.0)
			# Arms with claws
			Util.box(_vis, Vector3(0.16, 0.8, 0.16), Vector3(sx * 0.58, 1.05, -0.1), skin.darkened(0.2))
		# Tail
		Util.box(_vis, Vector3(0.1, 0.1, 0.8), Vector3(0, 0.5, 0.6), skin.darkened(0.3))
		if boss:
			scale = Vector3.ONE * 2.3
			var light := OmniLight3D.new()
			light.light_color = Color(1.0, 0.2, 0.1)
			light.light_energy = 2.0
			light.omni_range = 5.0
			light.position.y = 1.5
			add_child(light)

	func _process(delta: float) -> void:
		if dead:
			return
		_bob += delta * (6.0 if velocity.length() > 0.5 or not manager.is_host else 2.0)
		_vis.position.y = absf(sin(_bob)) * 0.12
		if not manager.is_host:
			var w: float = 1.0 - exp(-10.0 * delta)
			if global_position.distance_to(net_pos) > 8.0:
				global_position = net_pos
			global_position = global_position.lerp(net_pos, w)
			rotation.y = lerp_angle(rotation.y, net_yaw, w)

	## Host AI: walk to the closest player and attack.
	func think(delta: float, targets: Array, mgr: Node) -> void:
		_attack_cd -= delta
		_fire_cd -= delta
		if stun > 0.0:
			stun -= delta
			velocity = Vector3.ZERO
			return
		var best: Dictionary = {}
		var best_d: float = INF
		for t: Variant in targets:
			var tp: Vector3 = t["pos"]
			var dd: float = Vector2(tp.x - global_position.x, tp.z - global_position.z).length()
			if dd < best_d:
				best_d = dd
				best = t
		if best.is_empty():
			velocity = Vector3.ZERO
			return
		var tp: Vector3 = best["pos"]
		var to := Vector3(tp.x - global_position.x, 0.0, tp.z - global_position.z)
		var dir: Vector3 = to.normalized() if to.length() > 0.01 else Vector3.FORWARD
		rotation.y = atan2(-dir.x, -dir.z)
		var reach: float = 3.4 if boss else 1.5
		if best_d > reach * 0.85:
			velocity = dir * (BOSS_SPEED if boss else MINION_SPEED)
			move_and_slide()
			global_position.y = 0.0
		else:
			velocity = Vector3.ZERO
		if best_d <= reach and _attack_cd <= 0.0:
			_attack_cd = 1.6 if boss else 1.1
			_lunge()
			mgr.attack.emit(str(best["id"]), 2 if boss else 1, dir)
		if boss and _fire_cd <= 0.0 and best_d > 5.0 and best_d < 24.0:
			_fire_cd = 3.0
			var from: Vector3 = global_position + Vector3(0, 2.5, 0) + dir * 1.5
			mgr.throw_fireball(from, dir)
			mgr.outgoing.emit({"t": "fb", "a": [snappedf(from.x, 0.01), snappedf(from.y, 0.01), snappedf(from.z, 0.01)],
				"d": [snappedf(dir.x, 0.001), snappedf(dir.z, 0.001)]})

	func hit(dir: Vector3) -> void:
		manager.call("hit_demon", self, 1, Net.my_id)

	func hit_by_car(dir: Vector3) -> void:
		manager.call("hit_demon", self, 8 if boss else 3, Net.my_id)

	func flash() -> void:
		for m: StandardMaterial3D in _mats:
			m.emission_enabled = true
			m.emission = Color(1, 1, 1)
		get_tree().create_timer(0.08).timeout.connect(func() -> void:
			for m: StandardMaterial3D in _mats:
				m.emission_enabled = false)

	func _lunge() -> void:
		var t := create_tween()
		t.tween_property(_vis, "position:z", -0.6, 0.08)
		t.tween_property(_vis, "position:z", 0.0, 0.15)

	func slip_anim() -> void:
		var t := create_tween()
		t.tween_property(_vis, "rotation:x", -1.4, 0.2)
		t.tween_interval(maxf(stun - 0.4, 0.1))
		t.tween_property(_vis, "rotation:x", 0.0, 0.2)

	func die_anim() -> void:
		var t := create_tween()
		t.set_parallel(true)
		for m: StandardMaterial3D in _mats:
			m.albedo_color = Color(0.1, 0.05, 0.05)
		t.tween_property(_vis, "rotation:x", -1.5, 0.3)
		t.tween_property(_vis, "position:y", -1.2, 1.1).set_delay(0.3)
