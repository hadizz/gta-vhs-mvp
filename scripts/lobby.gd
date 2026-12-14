extends CanvasLayer
## Start menu: your name, play online (auto-joins a public room with space), play solo,
## and instructions. Shows how many players are online. Sits under the VHS layer, so it looks like
## a tape menu.

signal start_game
## Emitted the first time the menu is used with a finger, so touch controls can show at once.
signal touch_used

const STATUS_REFRESH: float = 5.0

var _font: SystemFont
var _root: Control
var _status: Label
var _rooms_label: Label
var _online_btn: Button
var _name_btn: Button
var _name_edit: LineEdit
var _buttons: Array[Button] = []
var _menu: VBoxContainer
var _help: VBoxContainer
var _help_grid: GridContainer
var _touched: bool = false
var _refresh: float = 0.0


func _ready() -> void:
	layer = 60
	_font = SystemFont.new()
	_font.font_names = PackedStringArray(["Menlo", "Monaco", "Courier New", "monospace"])
	_font.font_weight = 700

	_root = Control.new()
	add_child(_root)
	var bg := ColorRect.new()
	bg.color = Color(0.05, 0.03, 0.08, 0.72)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(bg)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	_root.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 14)
	center.add_child(col)
	_menu = col
	col.add_child(_text("GTA  VHS", 56, Color(1.0, 0.85, 0.35)))
	_rooms_label = _text("checking rooms...", 18, Color(0.85, 0.85, 0.8, 0.8))
	col.add_child(_rooms_label)
	if OS.has_feature("web"):
		_name_btn = _button("NAME: %s" % Net.my_name, _on_name_prompt)
		col.add_child(_name_btn)
	else:
		_name_edit = LineEdit.new()
		_name_edit.text = Net.my_name
		_name_edit.placeholder_text = "YOUR NAME"
		_name_edit.max_length = Net.NAME_MAX
		_name_edit.alignment = HORIZONTAL_ALIGNMENT_CENTER
		_name_edit.custom_minimum_size = Vector2(360, 56)
		_name_edit.add_theme_font_override("font", _font)
		_name_edit.add_theme_font_size_override("font_size", 26)
		col.add_child(_name_edit)
	_online_btn = _button("PLAY ONLINE", _on_online)
	col.add_child(_online_btn)
	col.add_child(_button("PLAY SOLO", _on_solo))
	col.add_child(_button("INSTRUCTIONS", _show_help.bind(true)))
	_build_help(center)
	_status = _text("", 18, Color(1.0, 0.55, 0.45))
	col.add_child(_status)

	Net.joined_room.connect(_on_joined)
	Net.connection_failed.connect(_on_failed)
	Net.status_received.connect(_on_status)
	Net.request_status()


func _process(delta: float) -> void:
	var vs: Vector2 = get_viewport().get_visible_rect().size
	var s: float = 1.8 if vs.y > vs.x else 1.0
	scale = Vector2(s, s)
	_root.position = Vector2.ZERO
	_root.size = vs / s
	if _help_grid != null:
		_help_grid.columns = 2 if _root.size.x > _root.size.y * 1.2 else 1
	_refresh += delta
	if _refresh >= STATUS_REFRESH:
		_refresh = 0.0
		Net.request_status()


## Mouse emulation from touch is off (so taps don't shoot), so route finger taps to buttons here.
func _input(event: InputEvent) -> void:
	var touch := event as InputEventScreenTouch
	if touch == null:
		return
	if not _touched:
		_touched = true
		touch_used.emit()
	get_viewport().set_input_as_handled()
	if touch.pressed:
		return
	var pos: Vector2 = touch.position / scale
	for b: Button in _buttons:
		if b.is_visible_in_tree() and not b.disabled and b.get_global_rect().has_point(pos):
			b.pressed.emit()
			return


func _on_name_prompt() -> void:
	var typed: String = Net.prompt_name(Net.my_name)
	if typed.strip_edges() != "":
		Net.set_name_and_save(typed)
		_name_btn.text = "NAME: %s" % Net.my_name


func _save_typed_name() -> void:
	if _name_edit != null:
		Net.set_name_and_save(_name_edit.text)
		_name_edit.text = Net.my_name


func _on_online() -> void:
	_save_typed_name()
	_status.text = "CONNECTING..."
	_status.add_theme_color_override("font_color", Color(0.9, 0.9, 0.85))
	_set_enabled(false)
	Net.play_online()


func _on_solo() -> void:
	_save_typed_name()
	Net.leave()
	Net.mode = Net.Mode.SOLO
	_close()


func _on_joined(_my_id: String, _slot: int, _peers: Array) -> void:
	_close()


func _on_failed(reason: String) -> void:
	Net.mode = Net.Mode.NONE
	_status.text = reason.to_upper()
	_status.add_theme_color_override("font_color", Color(1.0, 0.55, 0.45))
	_set_enabled(true)


func _on_status(rooms: Dictionary, _max_players: int) -> void:
	var total: int = 0
	for key: Variant in rooms.keys():
		total += int(rooms[key])
	if total == 0:
		_rooms_label.text = "nobody online"
	else:
		_rooms_label.text = "%d %s online" % [total, "player" if total == 1 else "players"]


const HELP_SECTIONS: Array[String] = [
	"""COMPUTER
W  walk toward the mouse
S  walk back
MOUSE  aim and turn
CLICK / SPACE  shoot
F  get in / out of a car
F1  VHS effect on / off
R  restart""",
	"""PHONE
LEFT STICK  walk any direction
FIRE  shoot (hold)
CAR  get in / out
       (shows near a car)""",
	"""GAME
Start without a gun. Grab a
gun for 20 bullets. Med kits
give back a heart. A bullet
takes 1 of your 3 hearts,
a car takes all 3.""",
]


func _build_help(parent: Control) -> void:
	_help = VBoxContainer.new()
	_help.add_theme_constant_override("separation", 14)
	_help.visible = false
	parent.add_child(_help)
	_help.add_child(_text("INSTRUCTIONS", 40, Color(1.0, 0.85, 0.35)))
	# Two columns on wide screens, one on tall ones (set in _process).
	_help_grid = GridContainer.new()
	_help_grid.add_theme_constant_override("h_separation", 48)
	_help_grid.add_theme_constant_override("v_separation", 18)
	_help.add_child(_help_grid)
	for section: String in HELP_SECTIONS:
		var body := _text(section, 18, Color(0.92, 0.92, 0.88))
		body.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		_help_grid.add_child(body)
	_help.add_child(_button("BACK", _show_help.bind(false)))


func _show_help(on: bool) -> void:
	_help.visible = on
	_menu.visible = not on


func _close() -> void:
	start_game.emit()
	queue_free()


func _set_enabled(on: bool) -> void:
	for b: Button in _buttons:
		b.disabled = not on


func _text(t: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = t
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_override("font", _font)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


func _button(t: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = t
	b.custom_minimum_size = Vector2(360, 60)
	b.add_theme_font_override("font", _font)
	b.add_theme_font_size_override("font_size", 26)
	b.add_theme_stylebox_override("normal", _box(Color(1, 1, 1, 0.08)))
	b.add_theme_stylebox_override("hover", _box(Color(1, 1, 1, 0.18)))
	b.add_theme_stylebox_override("pressed", _box(Color(1, 0.85, 0.35, 0.3)))
	b.add_theme_stylebox_override("disabled", _box(Color(1, 1, 1, 0.03)))
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	b.pressed.connect(cb)
	_buttons.append(b)
	return b


func _box(fill: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.border_color = Color(1, 1, 1, 0.6)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(6)
	return sb
