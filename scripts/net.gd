extends Node
## Autoload "Net": WebSocket connection to the relay (relay/ folder, Cloudflare) and the
## anonymous analytics check-ins. Survives scene reloads.
## Messages are small JSON dictionaries; see relay/src/index.js.

signal joined_room(my_id: String, slot: int, peers: Array)
signal peer_joined(id: String, slot: int, name: String)
signal peer_left(id: String)
signal car_owner_changed(car: int, owner: String)
signal car_denied(car: int)
signal message(msg: Dictionary)
signal connection_failed(reason: String)
signal disconnected
signal status_received(rooms: Dictionary, max_players: int)

enum Mode { NONE, SOLO, ONLINE }

## Deployed relay. A page URL like ?relay=ws://127.0.0.1:8787 (or `-- --relay=...` on
## desktop) overrides it for local testing.
const DEFAULT_RELAY: String = "wss://gta-vhs-relay.hadiz.workers.dev"
const PING_INTERVAL: float = 20.0
const BEAT_INTERVAL: float = 30.0
## A gap this long between check-ins (tab in the background, phone locked) starts a new session.
const SESSION_GAP_MS: int = 5 * 60 * 1000

var mode: Mode = Mode.NONE
var room: String = ""
var max_players: int = 8
var my_id: String = ""
var my_slot: int = 0
## This player's name, saved on the device. Shown above your head to other players.
var my_name: String = ""
## Pickups on the map when we joined ([{id, type, spot}]); later changes arrive as messages.
var welcome_items: Array = []
## Gameplay counters for this session, sent with each check-in (anonymous analytics).
var stats: Dictionary = {}

var _ws: WebSocketPeer
var _welcomed: bool = false
var _ping_timer: float = 0.0
var _retried_full: bool = false

var _pid: String = ""
var _sid: String = ""
var _beat_timer: float = 0.0
var _last_beat_ms: int = 0
var _beat_http: HTTPRequest
var _status_http: HTTPRequest


func _ready() -> void:
	_beat_http = HTTPRequest.new()
	_beat_http.timeout = 10.0
	add_child(_beat_http)
	_status_http = HTTPRequest.new()
	_status_http.timeout = 8.0
	_status_http.request_completed.connect(_on_status_completed)
	add_child(_status_http)
	_pid = _load_player_id()
	my_name = _load_name()


func is_online() -> bool:
	return mode == Mode.ONLINE and _welcomed


## Join a public room; the relay picks one with space (fills room 1 first).
func play_online() -> void:
	leave()
	_retried_full = false
	_open()


func _open() -> void:
	_ws = WebSocketPeer.new()
	_ws.inbound_buffer_size = 1 << 18
	var err: Error = _ws.connect_to_url("%s/play?name=%s" % [relay_url(), my_name.uri_encode()])
	if err != OK:
		_ws = null
		connection_failed.emit("Can't reach the game server")
		return
	mode = Mode.ONLINE
	_welcomed = false


func leave() -> void:
	if _ws != null:
		_ws.close()
	_ws = null
	_welcomed = false
	my_id = ""


func send(msg: Dictionary) -> void:
	if _ws != null and _welcomed and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_ws.send_text(JSON.stringify(msg))


## Ask how many players each room has (answer: status_received).
func request_status() -> void:
	if _status_http.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		return
	_status_http.request("%s/status" % http_url())


func _on_status_completed(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		return
	var parsed: Variant = JSON.parse_string(body.get_string_from_utf8())
	if parsed is Dictionary:
		var d: Dictionary = parsed
		var rooms: Dictionary = d.get("rooms", {})
		status_received.emit(rooms, int(d.get("max", 8)))


func _process(delta: float) -> void:
	_tick_beat(delta)
	if _ws == null:
		return
	_ws.poll()
	var state: WebSocketPeer.State = _ws.get_ready_state()
	if state == WebSocketPeer.STATE_OPEN:
		while _ws != null and _ws.get_available_packet_count() > 0:
			var text: String = _ws.get_packet().get_string_from_utf8()
			var parsed: Variant = JSON.parse_string(text)
			if parsed is Dictionary:
				_handle(parsed)
		_ping_timer += delta
		if _ping_timer > PING_INTERVAL:
			_ping_timer = 0.0
			send({"t": "p"})
	elif state == WebSocketPeer.STATE_CLOSED:
		var was_welcomed: bool = _welcomed
		_ws = null
		_welcomed = false
		if was_welcomed:
			disconnected.emit()
		else:
			connection_failed.emit("Can't reach the game server")


func _handle(msg: Dictionary) -> void:
	var t: String = str(msg.get("t", ""))
	match t:
		"welcome":
			_welcomed = true
			my_id = str(msg.get("id", ""))
			my_slot = int(msg.get("slot", 0))
			room = str(msg.get("room", "?"))
			max_players = int(msg.get("max", 8))
			var peers: Array = msg.get("peers", [])
			welcome_items = msg.get("items", [])
			joined_room.emit(my_id, my_slot, peers)
			beat_now()
		"full":
			_ws = null
			_welcomed = false
			if not _retried_full:
				_retried_full = true  # someone took the last slot at the same moment: try again
				_open()
			else:
				mode = Mode.NONE
				connection_failed.emit("All rooms are full right now")
		"join":
			peer_joined.emit(str(msg.get("id", "")), int(msg.get("slot", 0)), str(msg.get("name", "PLAYER")))
		"leave":
			peer_left.emit(str(msg.get("id", "")))
		"car_owner":
			car_owner_changed.emit(int(msg.get("car", -1)), str(msg.get("owner", "")))
		"deny":
			car_denied.emit(int(msg.get("car", -1)))
		_:
			message.emit(msg)


## Relay base URL for the WebSocket.
func relay_url() -> String:
	var q: String = url_param("relay")
	return q if q != "" else DEFAULT_RELAY


## Same server, for plain HTTP requests (status, analytics).
func http_url() -> String:
	return relay_url().replace("wss://", "https://").replace("ws://", "http://")


# --- Analytics ----------------------------------------------------------
# Anonymous: a random player id kept on this device, a random id per session, the mode
# and the device type. Sent when a game starts and every 30 s while it runs.

## Add to a session counter (shots, kills, ...).
func count(key: String, amount: int = 1) -> void:
	stats[key] = int(stats.get(key, 0)) + amount


func beat_now() -> void:
	if mode == Mode.NONE:
		return
	var now_ms: int = Time.get_ticks_msec()
	if _sid == "" or (_last_beat_ms > 0 and now_ms - _last_beat_ms > SESSION_GAP_MS):
		_sid = _random_id()
		stats = {}
	_last_beat_ms = now_ms
	_beat_timer = 0.0
	if _beat_http.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		_beat_http.cancel_request()
	var body: String = JSON.stringify({
		"sid": _sid, "pid": _pid, "mode": "online" if is_online() else "solo", "device": _device(),
		"stats": stats,
	})
	_beat_http.request("%s/beat" % http_url(), PackedStringArray(["Content-Type: application/json"]),
		HTTPClient.METHOD_POST, body)


func _tick_beat(delta: float) -> void:
	if mode == Mode.NONE or _sid == "":
		return
	_beat_timer += delta
	if _beat_timer >= BEAT_INTERVAL:
		beat_now()


static func _device() -> String:
	if OS.has_feature("web_android") or OS.has_feature("web_ios"):
		return "web-mobile"
	if OS.has_feature("web"):
		return "web-desktop"
	return "desktop"


static func _random_id() -> String:
	var bytes: PackedByteArray = Crypto.new().generate_random_bytes(16)
	return bytes.hex_encode()


static func _load_player_id() -> String:
	var path: String = "user://player_id.txt"
	if FileAccess.file_exists(path):
		var f: FileAccess = FileAccess.open(path, FileAccess.READ)
		if f != null:
			var saved: String = f.get_as_text().strip_edges()
			if saved.length() == 32:
				return saved
	var id: String = _random_id()
	var w: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if w != null:
		w.store_string(id)
	return id


# --- Player name --------------------------------------------------------

const NAME_PATH: String = "user://player_name.txt"
const NAME_MAX: int = 12


## Letters, digits, space, - and _; at most 12 characters; upper case to match the HUD.
static func clean_name(raw: String) -> String:
	var out: String = ""
	for ch: String in raw.strip_edges():
		var code: int = ch.unicode_at(0)
		var ok: bool = ch == " " or ch == "-" or ch == "_" or (code >= 48 and code <= 57) \
			or ch.to_upper() != ch.to_lower() or code > 0x5ff
		if ok:
			out += ch
	return out.strip_edges().left(NAME_MAX).to_upper()


func set_name_and_save(raw: String) -> void:
	var n: String = clean_name(raw)
	if n == "":
		return
	my_name = n
	var f: FileAccess = FileAccess.open(NAME_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(n)


static func _load_name() -> String:
	if FileAccess.file_exists(NAME_PATH):
		var f: FileAccess = FileAccess.open(NAME_PATH, FileAccess.READ)
		if f != null:
			var saved: String = clean_name(f.get_as_text())
			if saved != "":
				return saved
	return "PLAYER%d" % (randi() % 900 + 100)


## Text prompt in the browser (works with phone keyboards). "" if cancelled or not on the web.
static func prompt_name(current: String) -> String:
	if not OS.has_feature("web"):
		return ""
	var v: Variant = JavaScriptBridge.eval("prompt('Your name (max 12)', %s) || ''" % JSON.stringify(current))
	return str(v) if v != null else ""


# --- Page helpers -------------------------------------------------------

## Page URL parameter on the web; `-- --key=value` command-line argument on desktop.
static func url_param(key: String) -> String:
	if not OS.has_feature("web"):
		for arg: String in OS.get_cmdline_user_args():
			if arg.begins_with("--%s=" % key):
				return arg.get_slice("=", 1)
		return ""
	var v: Variant = JavaScriptBridge.eval("new URLSearchParams(location.search).get('%s') || ''" % key)
	return str(v) if v != null else ""
