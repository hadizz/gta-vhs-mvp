extends Node3D
## Builds the world from primitives, spawns player/cars/dummies, handles global input,
## and (online) mirrors the other players through the Net autoload.

const Util := preload("res://scripts/mesh_util.gd")
const CameraRig := preload("res://scripts/camera_rig.gd")
const Player := preload("res://scripts/player.gd")
const RemotePlayer := preload("res://scripts/remote_player.gd")
const Avatar := preload("res://scripts/avatar.gd")
const Dummy := preload("res://scripts/dummy.gd")
const Hud := preload("res://scripts/hud.gd")
const Car := preload("res://scripts/car.gd")
const TouchControls := preload("res://scripts/touch_controls.gd")
const Lobby := preload("res://scripts/lobby.gd")
const Pickups := preload("res://scripts/pickups.gd")
const Props := preload("res://scripts/props.gd")
const Hazards := preload("res://scripts/hazards.gd")
const Demons := preload("res://scripts/demons.gd")

const ENTER_DISTANCE: float = 4.5
## Driving is limited: after DRIVE_LIMIT seconds you're dropped out, and you can't get into
## any car again for CAR_COOLDOWN seconds.
const DRIVE_LIMIT: float = 20.0
const CAR_COOLDOWN: float = 10.0
const SOLID_MASK: int = 1 | 4 | 8
const SEND_RATE: float = 12.0
const RESPAWN_DELAY: float = 3.0

const STREET_LEN: float = 100.0
## Edge of the play area (square, centred on the crossing). Invisible walls keep players,
## cars and demons inside; a white curb marks it on the ground.
const MAP_HALF: float = 48.0
const STREET_W: float = 12.0
const SIDEWALK_W: float = 3.0

const GRASS := Color(0.33, 0.44, 0.27)
const ASPHALT := Color(0.21, 0.21, 0.24)
const SIDEWALK := Color(0.62, 0.59, 0.54)
const PAINT_YELLOW := Color(0.86, 0.74, 0.34)
const PAINT_WHITE := Color(0.85, 0.85, 0.82)

## Parked cars [x, z, yaw, color] (only one player can drive each), and one spawn point per player slot.
const CARS: Array = [
	[6.0, 3.0, -PI * 0.5, Color(0.88, 0.70, 0.26)],
	[-8.0, -3.5, PI * 0.5, Color(0.70, 0.22, 0.20)],
]
const SPAWNS: Array[Vector3] = [
	Vector3(3.0, 0.0, 0.3), Vector3(-8.0, 0.0, -0.5), Vector3(0.0, 0.0, -14.0), Vector3(0.0, 0.0, 14.0),
	Vector3(24.0, 0.0, 0.0), Vector3(-26.0, 0.0, 0.0), Vector3(0.0, 0.0, 32.0), Vector3(0.0, 0.0, -34.0),
]

@onready var camera_rig: CameraRig = $CameraRig
@onready var hud: Hud = $HUD
@onready var vhs_layer: CanvasLayer = $VHS

var player: Player
var cars: Array[Car] = []
var dummies: Array[Dummy] = []
var remotes: Dictionary = {}  # peer id -> RemotePlayer
var kills: int = 0

var _touch: TouchControls
var _driving: int = -1  # index of the car the local player drives
var _drive_time: float = 0.0
var _car_cooldown: float = 0.0
var _pending_claim: int = -1
var _send_timer: float = 0.0
var _down_dir: Vector3 = Vector3.FORWARD
var _lobby_touch: bool = false
var pickups: Pickups
var props: Props
var hazards: Hazards
var demons: Demons
var _peel_count: int = 0
## Lost the connection while playing online: keep trying to get back in.
var _reconnecting: bool = false
var _reconnect_tries: int = 0
var _boss_seen: bool = false
var _pending_item: int = -1
var _pending_item_time: float = 0.0


func _enter_tree() -> void:
	_setup_input()


func _ready() -> void:
	_build_environment()
	_build_ground_and_streets()
	_build_map_edge()
	_build_buildings()
	props = Props.new()
	add_child(props)
	props.broken.connect(_on_prop_broken)
	hazards = Hazards.new()
	add_child(hazards)
	hazards.exploded.connect(_on_exploded)
	demons = Demons.new()
	add_child(demons)
	demons.players_provider = _demon_targets
	demons.attack.connect(_on_demon_attack)
	demons.killed.connect(_on_demon_killed)
	demons.outgoing.connect(func(msg: Dictionary) -> void:
		if Net.is_online():
			Net.send(msg))
	demons.damage_request.connect(func(id: int, dmg: int) -> void:
		Net.send({"t": "dd", "id": id, "dmg": dmg}))
	demons.announce.connect(func(text: String) -> void: hud.show_message(text, 2.5))
	demons.set_physics_process(false)  # starts with the game
	_spawn_dummies()
	pickups = Pickups.new()
	add_child(pickups)
	for i: int in CARS.size():
		var def: Array = CARS[i]
		var c: Car = Car.new()
		c.body_color = def[3]
		c.position = Vector3(def[0], 0.0, def[1])
		c.rotation.y = def[2]
		c.home = c.position
		c.home_yaw = def[2]
		c.shot_at.connect(_on_car_shot)
		add_child(c)
		cars.append(c)
	hud.set_kills(kills)

	Net.joined_room.connect(_on_joined_room)
	Net.peer_joined.connect(_on_peer_joined)
	Net.peer_left.connect(_on_peer_left)
	Net.car_owner_changed.connect(_on_car_owner)
	Net.car_denied.connect(_on_car_denied)
	Net.message.connect(_on_net_message)
	Net.disconnected.connect(_on_disconnected)
	Net.connection_failed.connect(func(_reason: String) -> void:
		if _reconnecting:
			_schedule_reconnect())

	if Net.mode == Net.Mode.SOLO:
		_start_game()  # solo restart (R) reloads the scene: skip the menu
	else:
		var focus := Node3D.new()
		add_child(focus)
		focus.position = SPAWNS[0]
		camera_rig.set_target(focus, true)
		var lobby: Lobby = Lobby.new()
		lobby.start_game.connect(_start_game)
		lobby.touch_used.connect(_on_lobby_touch)
		add_child(lobby)


func _on_lobby_touch() -> void:
	_lobby_touch = true


func _start_game() -> void:
	var slot: int = Net.my_slot if Net.is_online() else 0
	player = Player.new()
	player.camera_rig = camera_rig
	player.shirt_color = Avatar.SLOT_COLORS[slot % Avatar.SLOT_COLORS.size()]
	player.position = SPAWNS[slot % SPAWNS.size()]
	player.fired.connect(_on_player_fired)
	player.grenade_thrown.connect(_on_grenade_thrown)
	player.banana_dropped.connect(_on_banana_dropped)
	demons.set_physics_process(true)
	add_child(player)
	hud.set_player_name(Net.my_name)
	if not Net.is_online():
		pickups.start_local()
	camera_rig.set_target(player, true)
	_add_touch_controls()
	if _lobby_touch:
		_touch.activate()
	_update_room_label()
	Net.beat_now()


func _process(delta: float) -> void:
	if player == null:
		return
	hud.set_status(player.hearts, player.ammo, _driving >= 0, player.weapon_name(), player.grenades, player.bananas)
	_update_car_timer(delta)
	demons.is_host = _am_host()
	var boss: float = demons.boss_health()
	hud.set_boss(boss)
	_check_peels()
	if _touch != null:
		_touch.show_car = _driving >= 0 or (not player.is_down() and _nearest_free_car() >= 0)
	_check_pickups(delta)
	if not Net.is_online():
		return
	_send_timer += delta
	if _send_timer >= 1.0 / SEND_RATE:
		_send_timer = 0.0
		_send_state()


func _unhandled_input(event: InputEvent) -> void:
	if player == null:
		return
	if event.is_action_pressed("restart"):
		if Net.is_online():
			_respawn_local()  # reloading would desync the shared world
		else:
			get_tree().reload_current_scene()
	elif event.is_action_pressed("toggle_vhs"):
		vhs_layer.visible = not vhs_layer.visible
		hud.set_overlay_visible(vhs_layer.visible)
	elif event.is_action_pressed("interact"):
		_toggle_car()


# --- Car enter / exit ---------------------------------------------------

func _toggle_car() -> void:
	if _driving >= 0:
		_exit_car()
		return
	if player.is_down() or _pending_claim >= 0:
		return
	var best: int = _nearest_free_car()
	if best == -1:
		return
	if Net.is_online():
		_pending_claim = best
		Net.send({"t": "claim", "car": best})
	else:
		_enter_car(best)


func _update_car_timer(delta: float) -> void:
	_car_cooldown = maxf(_car_cooldown - delta, 0.0)
	if _driving >= 0:
		_drive_time += delta
		var left: float = DRIVE_LIMIT - _drive_time
		hud.set_car_timer("CAR %d" % ceili(left), left <= 5.0)
		if left <= 0.0:
			_exit_car()
			_car_cooldown = CAR_COOLDOWN
			hud.show_message("OUT OF GAS", 1.5)
	elif _car_cooldown > 0.0:
		hud.set_car_timer("NEXT CAR IN %d" % ceili(_car_cooldown), false)
	else:
		hud.set_car_timer("", false)


## Closest car nobody drives, within ENTER_DISTANCE; -1 if none (or still on cooldown).
func _nearest_free_car() -> int:
	if _car_cooldown > 0.0:
		return -1
	var best: int = -1
	var best_d: float = ENTER_DISTANCE
	for i: int in cars.size():
		var d: float = player.global_position.distance_to(cars[i].global_position)
		if d < best_d and cars[i].owner_id == "":
			best = i
			best_d = d
	return best


func _enter_car(i: int) -> void:
	Net.count("cars")
	_driving = i
	_drive_time = 0.0
	var c: Car = cars[i]
	c.driving = true
	c.moved_by_me = true
	player.visible = false
	player.process_mode = Node.PROCESS_MODE_DISABLED  # also removes its collider
	camera_rig.set_target(c)


func _exit_car() -> void:
	var c: Car = cars[_driving]
	c.driving = false
	c.velocity = Vector3.ZERO  # handbrake: keeps every screen's copy of the car in sync
	player.global_position = _exit_spot(c)
	player.visible = true
	player.process_mode = Node.PROCESS_MODE_INHERIT
	camera_rig.set_target(player)
	if Net.is_online():
		_send_state()  # final car position before releasing it
		Net.send({"t": "release"})
	_driving = -1


## Driver door (left side); falls back to the right side or behind if blocked.
func _exit_spot(c: Car) -> Vector3:
	var space := get_world_3d().direct_space_state
	for local: Vector3 in [Vector3(-1.9, 0.0, 0.0), Vector3(1.9, 0.0, 0.0), Vector3(0.0, 0.0, 3.2)]:
		var p: Vector3 = c.global_transform * local
		p.y = 0.0
		var q := PhysicsPointQueryParameters3D.new()
		q.position = p + Vector3(0.0, 1.0, 0.0)
		q.collision_mask = SOLID_MASK
		if space.intersect_point(q).is_empty():
			return p
	return c.global_position + Vector3(0.0, 0.0, 3.2)


func _add_touch_controls() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 110  # above the VHS filter so the controls stay crisp
	add_child(layer)
	_touch = TouchControls.new()
	_touch.player = player
	_touch.touch_detected.connect(_on_touch_detected)
	layer.add_child(_touch)


func _on_touch_detected() -> void:
	player.touch_mode = true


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
		d.rotation.y = float(i) * 1.3  # same on every screen
		d.killed.connect(_on_dummy_killed.bind(i))
		add_child(d)
		dummies.append(d)


func _on_dummy_killed(dir: Vector3, index: int) -> void:
	Net.count("dummy_kills")
	kills += 1
	hud.set_kills(kills)
	if Net.is_online():
		Net.send({"t": "dummy", "i": index, "dx": _r(dir.x), "dz": _r(dir.z)})


# --- Online -------------------------------------------------------------

func _on_joined_room(_my_id: String, _slot: int, peers: Array) -> void:
	if _reconnecting:
		_reconnecting = false
		pickups.local_spawning = false
		hud.show_message("BACK ONLINE", 1.5)
		if player != null:
			_send_state()
	pickups.set_items(Net.welcome_items)
	for p: Variant in peers:
		var peer: Dictionary = p
		_add_remote(str(peer.get("id", "")), int(peer.get("slot", 0)), str(peer.get("name", "PLAYER")))
		var car_i: int = int(peer.get("car", -1))
		if car_i >= 0 and car_i < cars.size():
			_on_car_owner(car_i, str(peer.get("id", "")))
	_update_room_label()


func _on_peer_joined(id: String, slot: int, peer_name: String) -> void:
	_add_remote(id, slot, peer_name)
	hud.show_message("%s JOINED" % peer_name)
	_update_room_label()
	# Late joiner: tell them where the cars I moved are now.
	for i: int in cars.size():
		var c: Car = cars[i]
		if c.moved_by_me and c.owner_id == "":
			Net.send({"t": "car", "i": i, "x": _r(c.global_position.x), "z": _r(c.global_position.z),
				"r": _r(c.rotation.y)})


func _on_peer_left(id: String) -> void:
	var rp: RemotePlayer = remotes.get(id)
	if rp != null:
		hud.show_message("%s LEFT" % rp.player_name)
		rp.queue_free()
	remotes.erase(id)
	_update_room_label()


func _add_remote(id: String, slot: int, peer_name: String) -> void:
	if id == "" or remotes.has(id):
		return
	var rp: RemotePlayer = RemotePlayer.new()
	rp.peer_id = id
	rp.slot = slot
	rp.player_name = peer_name
	rp.hit_requested.connect(_on_remote_hit_requested)
	add_child(rp)
	remotes[id] = rp


func _on_car_owner(car_i: int, driver: String) -> void:
	if car_i < 0 or car_i >= cars.size():
		return
	var c: Car = cars[car_i]
	c.owner_id = driver
	c.set_remote(driver != "" and driver != Net.my_id)
	if driver == Net.my_id and _pending_claim == car_i:
		_pending_claim = -1
		if not player.is_down():
			_enter_car(car_i)
		else:
			Net.send({"t": "release"})


func _on_car_denied(car_i: int) -> void:
	if _pending_claim == car_i:
		_pending_claim = -1
		hud.show_message("CAR TAKEN", 1.2)


func _send_state() -> void:
	var msg: Dictionary = {
		"t": "s", "x": _r(player.global_position.x), "z": _r(player.global_position.z),
		"r": _r(player.yaw()), "c": _driving, "d": 1 if player.is_down() else 0,
		"h": player.hearts, "a": 1 if player.ammo > 0 else 0,
		"dx": _r(_down_dir.x), "dz": _r(_down_dir.z),
	}
	if _driving >= 0:
		var c: Car = cars[_driving]
		msg["x"] = _r(c.global_position.x)
		msg["z"] = _r(c.global_position.z)
		msg["cx"] = msg["x"]
		msg["cz"] = msg["z"]
		msg["cr"] = _r(c.rotation.y)
		msg["cv"] = _r(c.forward_speed())
		msg["cs"] = _r(c.steer_amount())
	Net.send(msg)


func _on_net_message(msg: Dictionary) -> void:
	var from: String = str(msg.get("from", ""))
	var rp: RemotePlayer = remotes.get(from)
	match str(msg.get("t", "")):
		"s":
			if rp == null:
				return
			rp.apply_state(msg)
			var ci: int = int(msg.get("c", -1))
			if ci >= 0 and ci < cars.size() and cars[ci].owner_id == from:
				cars[ci].apply_remote(float(msg.get("cx", 0.0)), float(msg.get("cz", 0.0)),
					float(msg.get("cr", 0.0)), float(msg.get("cv", 0.0)), float(msg.get("cs", 0.0)))
		"shot":
			var a: Array = msg.get("a", [])
			var b: Array = msg.get("b", [])
			if a.size() == 3 and b.size() == 3:
				Avatar.spawn_tracer(self, Vector3(a[0], a[1], a[2]), Vector3(b[0], b[1], b[2]))
			if rp != null:
				rp.show_shot()
		"hit":
			if str(msg.get("target", "")) == Net.my_id:
				_on_hit_by(from, Vector3(float(msg.get("dx", 0.0)), 0.0, float(msg.get("dz", 1.0))),
					clampi(int(msg.get("dmg", 1)), 1, 3))
		"ko":
			_on_ko(from, str(msg.get("by", "")))
		"nade":
			var na: Array = msg.get("a", [])
			var nb: Array = msg.get("b", [])
			if na.size() == 3 and nb.size() == 2:
				hazards.throw_grenade(Vector3(na[0], na[1], na[2]), Vector3(nb[0], 0.0, nb[1]), from)
		"peel":
			hazards.add_peel(str(msg.get("id", "")), Vector3(float(msg.get("x", 0.0)), 0.0, float(msg.get("z", 0.0))), from)
		"peel_gone":
			hazards.remove_peel(str(msg.get("id", "")))
		"prop":
			var pi: int = int(msg.get("i", -1))
			var was_whole: bool = pi >= 0 and pi < props.props.size() and not props.props[pi].is_broken
			props.break_silent(pi)
			if was_whole and Props.LIST[pi][0] == "barrel":
				hazards.explode(props.props[pi].global_position, Props.BARREL_RADIUS, from)
		"dm":
			if not demons.is_host:
				demons.apply_snapshot(int(msg.get("w", 0)), msg.get("d", []))
		"dd":
			if demons.is_host:
				demons.damage(int(msg.get("id", 0)), clampi(int(msg.get("dmg", 1)), 1, 8), from)
		"dk":
			_on_demon_killed_msg(int(msg.get("id", 0)), str(msg.get("by", "")), int(msg.get("b", 0)) == 1)
		"dmsg":
			hud.show_message(str(msg.get("text", "")), 2.5)
		"fb":
			var fa: Array = msg.get("a", [])
			var fd: Array = msg.get("d", [])
			if fa.size() == 3 and fd.size() == 2 and not demons.is_host:
				demons.throw_fireball(Vector3(fa[0], fa[1], fa[2]), Vector3(fd[0], 0.0, fd[1]))
		"dhit":
			if str(msg.get("target", "")) == Net.my_id:
				_on_hit_by("", Vector3(float(msg.get("dx", 0.0)), 0.0, float(msg.get("dz", 1.0))),
					clampi(int(msg.get("dmg", 1)), 1, 3))
		"boom":
			var bi: int = int(msg.get("car", -1))
			if bi >= 0 and bi < cars.size():
				cars[bi].explode()
		"dummy":
			var di: int = int(msg.get("i", -1))
			if di >= 0 and di < dummies.size():
				dummies[di].hit_silent(Vector3(float(msg.get("dx", 0.0)), 0.0, float(msg.get("dz", 1.0))))
		"item_add":
			var item: Dictionary = msg.get("item", {})
			pickups.add_item(int(item.get("id", 0)), str(item.get("type", "")), int(item.get("spot", -1)))
		"item_taken":
			_on_item_taken(int(msg.get("id", 0)), str(msg.get("type", "")), str(msg.get("by", "")))
		"car":
			var i: int = int(msg.get("i", -1))
			if i >= 0 and i < cars.size() and cars[i].owner_id == "" and _driving != i:
				cars[i].place(float(msg.get("x", 0.0)), float(msg.get("z", 0.0)), float(msg.get("r", 0.0)))


func _on_player_fired(from: Vector3, end: Vector3) -> void:
	Net.count("shots")
	if Net.is_online():
		Net.send({"t": "shot", "a": [_r(from.x), _r(from.y), _r(from.z)], "b": [_r(end.x), _r(end.y), _r(end.z)]})


## A local bullet or car touched another player: the victim's game decides.
func _on_remote_hit_requested(peer_id: String, dir: Vector3, damage: int) -> void:
	Net.send({"t": "hit", "target": peer_id, "dmg": damage, "dx": _r(dir.x), "dz": _r(dir.z)})


func _on_hit_by(shooter: String, dir: Vector3, damage: int) -> void:
	if player == null:
		return
	# The on-foot body is hidden while driving, so check "down" directly for drivers.
	if (_driving >= 0 and player.is_down()) or (_driving < 0 and not player.can_be_hit()):
		return
	if not player.take_damage(damage):
		_send_state()  # show the lost heart on other screens right away
		return
	_on_hit_by_after_damage(shooter, dir)


## The last heart is gone: fall, tell everyone, respawn soon.
func _on_hit_by_after_damage(shooter: String, dir: Vector3) -> void:
	if _driving >= 0:
		_blow_up_my_car()
	_down_dir = dir
	player.knock_down(dir)
	Net.count("deaths")
	var killer: RemotePlayer = remotes.get(shooter)
	hud.show_message("WASTED BY %s" % killer.player_name if killer != null else "WASTED", RESPAWN_DELAY)
	Net.send({"t": "ko", "by": shooter})
	_send_state()
	get_tree().create_timer(RESPAWN_DELAY).timeout.connect(_respawn_local)


## A bullet hit a car: if another player drives it, that player loses a heart.
func _on_car_shot(body: CharacterBody3D, dir: Vector3) -> void:
	var c: Car = body as Car
	if Net.is_online() and c.owner_id != "" and c.owner_id != Net.my_id:
		Net.send({"t": "hit", "target": c.owner_id, "dmg": 1, "dx": _r(dir.x), "dz": _r(dir.z)})


## Killed while driving: the car explodes, the driver falls out next to it, and once the
## driver has respawned the car goes back to where it was parked at the start.
func _blow_up_my_car() -> void:
	var i: int = _driving
	var c: Car = cars[i]
	_exit_car()  # driver lands at the door
	c.explode()
	if Net.is_online():
		Net.send({"t": "boom", "car": i})
		_send_state()
	# After the driver has respawned elsewhere, so the car never lands on the body.
	get_tree().create_timer(RESPAWN_DELAY + 0.3).timeout.connect(_return_car_home.bind(i))


func _return_car_home(i: int) -> void:
	var c: Car = cars[i]
	if c.owner_id != "" or _driving == i:
		return  # someone already took it
	c.place(c.home.x, c.home.z, c.home_yaw)
	if Net.is_online():
		Net.send({"t": "car", "i": i, "x": _r(c.home.x), "z": _r(c.home.z), "r": _r(c.home_yaw)})


func _on_ko(victim: String, by: String) -> void:
	var v: RemotePlayer = remotes.get(victim)
	var victim_name: String = v.player_name if v != null else "SOMEONE"
	if by == Net.my_id:
		Net.count("kills")
		kills += 1
		hud.set_kills(kills)
		hud.show_message("YOU WASTED %s" % victim_name, 1.6)
	else:
		var k: RemotePlayer = remotes.get(by)
		if k != null:
			hud.show_message("%s WASTED %s" % [k.player_name, victim_name], 1.6)


# --- Grenades, peels, props, explosions -------------------------------------

func _on_grenade_thrown(from: Vector3, target: Vector3) -> void:
	hazards.throw_grenade(from, target, Net.my_id)
	if Net.is_online():
		Net.send({"t": "nade", "a": [_r(from.x), _r(from.y), _r(from.z)], "b": [_r(target.x), _r(target.z)]})


func _on_banana_dropped(pos: Vector3) -> void:
	_peel_count += 1
	var id: String = "%s-%d" % [Net.my_id, _peel_count]
	hazards.add_peel(id, pos, Net.my_id)
	if Net.is_online():
		Net.send({"t": "peel", "id": id, "x": _r(pos.x), "z": _r(pos.z)})


func _peel_gone(id: String) -> void:
	hazards.remove_peel(id)
	if Net.is_online():
		Net.send({"t": "peel_gone", "id": id})


## Your player or your car stepped on a peel; the host also checks its demons.
func _check_peels() -> void:
	if player == null:
		return
	if _driving >= 0:
		var c: Car = cars[_driving]
		var cid: String = hazards.peel_at(c.global_position, 1.6, "")
		if cid != "":
			_peel_gone(cid)
			c.spin_out()
	elif not player.is_down():
		var id: String = hazards.peel_at(player.global_position, 0.75, Net.my_id)
		if id != "":
			var by: String = hazards.peel_owner(id)
			_peel_gone(id)
			var dir: Vector3 = Vector3(-sin(player.yaw()), 0.0, -cos(player.yaw()))
			hud.show_message("SLIPPED!", 1.0)
			if player.take_damage(1):
				_on_hit_by_after_damage(by, dir)
			else:
				player.slip(dir)
				_send_state()
	if demons.is_host:
		for d: Variant in demons.demon_list():
			var dn: Node3D = d
			var did: String = hazards.peel_at(dn.global_position, 1.0, "")
			if did != "":
				_peel_gone(did)
				demons.stun(d, 2.5)


func _on_prop_broken(index: int, by_me: bool, explodes: bool, pos: Vector3) -> void:
	if by_me and Net.is_online():
		Net.send({"t": "prop", "i": index})
	if explodes:
		# Barrel. Broken by this game's bullet/car: this game is the cause. Broken by an
		# explosion: every screen gets here on its own, so the blast is local everywhere.
		hazards.explode(pos, Props.BARREL_RADIUS, Net.my_id if by_me else "")


func _on_exploded(pos: Vector3, radius: float, by: String) -> void:
	props.blast(pos, radius)
	var mine: bool = by == Net.my_id
	# Your own player or car.
	if player != null:
		var me: Vector3 = cars[_driving].global_position if _driving >= 0 else player.global_position
		var d: float = Vector2(me.x - pos.x, me.z - pos.z).length()
		if d <= radius:
			var dir := Vector3(me.x - pos.x, 0.0, me.z - pos.z).normalized()
			_on_hit_by(by, dir, 3 if d < radius * 0.5 else 2)
	# Dummies: whoever caused it knocks them over (and tells the others).
	if mine:
		for d: Dummy in dummies:
			if not d.is_down() and d.global_position.distance_to(pos) <= radius:
				d.hit((d.global_position - pos).normalized())
	# Demons: the host applies the damage.
	if demons.is_host:
		for dm: Variant in demons.demon_list():
			var dn: Node3D = dm
			if Vector2(dn.global_position.x - pos.x, dn.global_position.z - pos.z).length() <= radius + 0.5:
				demons.damage(dn.get("id"), 4, by)


# --- Demons -------------------------------------------------------------

## Host: the lowest slot in the room (solo: always).
func _am_host() -> bool:
	if not Net.is_online():
		return true
	for id: Variant in remotes:
		var rp: RemotePlayer = remotes[id]
		if rp.slot < Net.my_slot:
			return false
	return true


## Players the demons can go for: everyone standing (host only).
func _demon_targets() -> Array:
	var out: Array = []
	if player != null and not player.is_down():
		var p: Vector3 = cars[_driving].global_position if _driving >= 0 else player.global_position
		out.append({"id": Net.my_id, "pos": p})
	for id: Variant in remotes:
		var rp: RemotePlayer = remotes[id]
		if not rp.is_down():
			out.append({"id": str(id), "pos": rp.global_position})
	return out


func _on_demon_attack(target: String, dmg: int, dir: Vector3) -> void:
	if target == Net.my_id:
		_on_hit_by("", dir, dmg)
	elif Net.is_online():
		Net.send({"t": "dhit", "target": target, "dmg": dmg, "dx": _r(dir.x), "dz": _r(dir.z)})


## Host: a demon died here.
func _on_demon_killed(id: int, by: String, boss: bool) -> void:
	if Net.is_online():
		Net.send({"t": "dk", "id": id, "by": by, "b": 1 if boss else 0})
	_credit_demon(by, boss)


## Non-host: the host says a demon died.
func _on_demon_killed_msg(id: int, by: String, boss: bool) -> void:
	demons.on_killed(id)
	_credit_demon(by, boss)


func _credit_demon(by: String, boss: bool) -> void:
	if by == Net.my_id:
		Net.count("dummy_kills")
		kills += 5 if boss else 1
		hud.set_kills(kills)
	if boss:
		var who: String = Net.my_name
		if by != Net.my_id:
			var k: RemotePlayer = remotes.get(by)
			who = k.player_name if k != null else "SOMEONE"
		hud.show_message("BOSS DOWN! · %s" % who, 3.0)


func _respawn_local() -> void:
	if player == null:
		return
	if _driving >= 0:
		_exit_car()
	var slot: int = Net.my_slot if Net.is_online() else 0
	var base: Vector3 = SPAWNS[(slot + randi() % SPAWNS.size()) % SPAWNS.size()]
	player.respawn(base + Vector3(randf_range(-1.5, 1.5), 0.0, randf_range(-1.5, 1.5)))
	if Net.is_online():
		_send_state()


func _on_disconnected() -> void:
	if _driving >= 0:
		_exit_car()
	for id: Variant in remotes.keys():
		var rp: RemotePlayer = remotes[id]
		rp.queue_free()
	remotes.clear()
	for c: Car in cars:
		c.owner_id = ""
		c.set_remote(false)
	Net.mode = Net.Mode.SOLO
	pickups.set_items([])
	pickups.start_local()
	hud.show_message("CONNECTION LOST · RECONNECTING", 3.0)
	_update_room_label()
	Net.beat_now()
	# Phones drop the connection when the screen locks or the tab sleeps. Rejoin by itself
	# (playing on solo meanwhile), instead of staying offline where shots hurt nobody.
	_reconnecting = true
	_reconnect_tries = 0
	_schedule_reconnect()


func _schedule_reconnect() -> void:
	if not _reconnecting:
		return
	_reconnect_tries += 1
	if _reconnect_tries > 8:
		_reconnecting = false
		hud.show_message("OFFLINE · PRESS R TO RESTART", 3.0)
		return
	get_tree().create_timer(minf(2.0 * _reconnect_tries, 10.0)).timeout.connect(func() -> void:
		if _reconnecting and not Net.is_online():
			Net.play_online())


# --- Pickups ------------------------------------------------------------

func _check_pickups(delta: float) -> void:
	if _pending_item >= 0:
		_pending_item_time += delta
		if _pending_item_time > 2.0:
			_pending_item = -1  # no answer from the server: allow another try
		return
	if _driving >= 0 or player.is_down():
		return
	var item: Dictionary = pickups.item_near(player.global_position, _wants_item)
	if item.is_empty():
		return
	var id: int = item["id"]
	if Net.is_online():
		_pending_item = id
		_pending_item_time = 0.0
		Net.send({"t": "take", "id": id})
	else:
		pickups.remove_item(id)
		_apply_item(str(item["type"]))


func _wants_item(type: String) -> bool:
	return player.wants(type)


func _on_item_taken(id: int, type: String, by: String) -> void:
	pickups.remove_item(id)
	if id == _pending_item:
		_pending_item = -1
	if by == Net.my_id:
		_apply_item(type)


func _apply_item(type: String) -> void:
	if Player.WEAPONS.has(type):
		player.give_weapon(type)
		Net.count("guns")
		hud.show_message("%s  +%d" % [player.weapon_name(), player.ammo], 1.2)
	elif type == "nade":
		player.add_throwables("nade")
		Net.count("guns")
		hud.show_message("GRENADES: %d  (G)" % player.grenades, 1.4)
	elif type == "banana":
		player.add_throwables("banana")
		Net.count("guns")
		hud.show_message("BANANAS: %d  (B)" % player.bananas, 1.4)
	elif type == "med":
		player.heal()
		Net.count("meds")
		hud.show_message("+1 HEART", 1.2)
	if Net.is_online():
		_send_state()


func _update_room_label() -> void:
	if Net.is_online():
		var n: int = remotes.size() + 1
		hud.set_room("%d %s IN THE GAME" % [n, "PLAYER" if n == 1 else "PLAYERS"])
	else:
		hud.set_room("")


static func _r(v: float) -> float:
	return snappedf(v, 0.01)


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
	_add_keys("grenade", [KEY_G, KEY_Q])
	_add_keys("banana", [KEY_B, KEY_E])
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
	if is_phone():
		# Phones got hot and laggy: drop the expensive bits and cap the frame rate.
		sun.shadow_enabled = false
		env.glow_enabled = false
		var vp: Viewport = get_viewport()
		vp.msaa_3d = Viewport.MSAA_DISABLED
		vp.scaling_3d_scale = 0.5
		Engine.max_fps = 30
		Engine.physics_ticks_per_second = 30
		Engine.max_physics_steps_per_frame = 4


static func is_phone() -> bool:
	return OS.has_feature("web_android") or OS.has_feature("web_ios") \
		or OS.has_feature("android") or OS.has_feature("ios")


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


func _build_map_edge() -> void:
	for side: int in 4:
		var along_x: bool = side < 2
		var sgn: float = -1.0 if side % 2 == 0 else 1.0
		var size := Vector3(MAP_HALF * 2.0 + 2.0, 6.0, 1.0) if along_x else Vector3(1.0, 6.0, MAP_HALF * 2.0 + 2.0)
		var pos := Vector3(0.0, 3.0, sgn * (MAP_HALF + 0.5)) if along_x else Vector3(sgn * (MAP_HALF + 0.5), 3.0, 0.0)
		var wall := StaticBody3D.new()
		wall.collision_layer = 1
		wall.collision_mask = 0
		wall.position = pos
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = size
		shape.shape = box
		wall.add_child(shape)
		add_child(wall)
		# Visible curb on the ground along the wall.
		var curb := Vector3(size.x, 0.25, 0.5) if along_x else Vector3(0.5, 0.25, size.z)
		Util.box(self, curb, Vector3(pos.x, 0.12, pos.z) - (Vector3(0, 0, sgn * 0.75) if along_x else Vector3(sgn * 0.75, 0, 0)), PAINT_WHITE)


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
	_building(Vector2(20.0, 34.0), Vector3(10.0, 14.0, 8.0), Color(0.40, 0.36, 0.52))
	_building(Vector2(-20.0, -34.0), Vector3(10.0, 7.0, 8.0), Color(0.58, 0.52, 0.40))


func _building(center: Vector2, size: Vector3, color: Color) -> void:
	var b: StaticBody3D = Util.static_box(self, size, Vector3(center.x, size.y * 0.5, center.y), color)
	# Roof trim and a darker roof cap for a bit of readability from above.
	Util.box(b, Vector3(size.x + 0.3, 0.3, size.z + 0.3), Vector3(0.0, size.y * 0.5, 0.0), color.darkened(0.25))
	Util.box(b, Vector3(size.x - 1.0, 0.05, size.z - 1.0), Vector3(0.0, size.y * 0.5 + 0.16, 0.0), color.darkened(0.45))
