extends CanvasLayer
## Game HUD in two layers:
## - this layer (under the VHS filter): the camcorder overlay (REC, PLAY, date, clock),
##   which is meant to look like text burned into the tape;
## - a top layer (above the VHS filter): everything you need to read, with dark outlines:
##   hearts, ammo, kills, centre messages, room line, controls hint.

const START_SECONDS: int = 30 * 60  # fake clock starts at 00:30:00
const TOP_LAYER: int = 105  # VHS filter is 100, touch controls 110
const HEART_RED := Color(1.0, 0.22, 0.25)
const HEART_EMPTY := Color(1.0, 1.0, 1.0, 0.25)

var _top: CanvasLayer
var _top_root: Control
var _root: Control
var _overlay: Control
var _rec_label: Label
var _play_label: Label
var _date_label: Label
var _time_label: Label
var _kills_label: Label
var _hint_label: Label
var _room_label: Label
var _feed_label: Label
var _ammo_label: Label
var _hearts_view: Control
var _hearts: int = 3
var _feed_time: float = 0.0
var _t: float = 0.0


func _ready() -> void:
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Menlo", "Monaco", "Courier New", "monospace"])
	font.font_weight = 700

	# Camcorder overlay, under the filter (keeps the VHS look).
	_root = _full_rect(self)
	_overlay = _full_rect(_root)
	var tape := _settings(font, 30, Color(0.96, 0.96, 0.92), 0)
	var tape_red := _settings(font, 30, Color(1.0, 0.16, 0.12), 0)
	_rec_label = _label(_overlay, "● REC", tape_red, Vector2(0, 0), Vector2(40, 28), 260.0, HORIZONTAL_ALIGNMENT_LEFT)
	_play_label = _label(_overlay, "PLAY ▶", tape, Vector2(1, 0), Vector2(-300, 28), 260.0, HORIZONTAL_ALIGNMENT_RIGHT)
	_date_label = _label(_overlay, "DEC 11 2026", tape, Vector2(0, 1), Vector2(40, -112), 400.0, HORIZONTAL_ALIGNMENT_LEFT)
	_time_label = _label(_overlay, "00:30:00", tape, Vector2(0, 1), Vector2(40, -74), 400.0, HORIZONTAL_ALIGNMENT_LEFT)

	# Readable layer, above the filter.
	_top = CanvasLayer.new()
	_top.layer = TOP_LAYER
	add_child(_top)
	_top_root = _full_rect(_top)
	var big := _settings(font, 30, Color(1.0, 1.0, 0.96), 8)
	var small := _settings(font, 17, Color(1.0, 1.0, 0.96), 6)
	var msg := _settings(font, 44, Color(1.0, 0.86, 0.3), 10)

	_hearts_view = Control.new()
	_hearts_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hearts_view.position = Vector2(40, 92)
	_hearts_view.size = Vector2(150, 40)
	_hearts_view.draw.connect(_draw_hearts)
	_top_root.add_child(_hearts_view)
	_ammo_label = _label(_top_root, "NO GUN", small, Vector2(0, 0), Vector2(40, 136), 420.0, HORIZONTAL_ALIGNMENT_LEFT)

	_kills_label = _label(_top_root, "KILLS 00", big, Vector2(1, 1), Vector2(-340, -74), 300.0, HORIZONTAL_ALIGNMENT_RIGHT)
	_hint_label = _label(_top_root, "WASD move · mouse aim · click shoot · F car · F1 VHS · R restart",
		small, Vector2(0.5, 0), Vector2(-450, 70), 900.0, HORIZONTAL_ALIGNMENT_CENTER)
	_room_label = _label(_top_root, "", small, Vector2(0.5, 0), Vector2(-450, 98), 900.0, HORIZONTAL_ALIGNMENT_CENTER)
	_feed_label = _label(_top_root, "", msg, Vector2(0.5, 0.5), Vector2(-500, -150), 1000.0, HORIZONTAL_ALIGNMENT_CENTER)
	_feed_label.offset_bottom = _feed_label.offset_top + 60.0


func _process(delta: float) -> void:
	_t += delta
	_fit_screen()
	_rec_label.visible = fmod(_t, 1.0) < 0.6
	var total: int = START_SECONDS + int(_t)
	var h: int = floori(total / 3600.0)
	var m: int = floori((total % 3600) / 60.0)
	var s: int = total % 60
	_time_label.text = "%02d:%02d:%02d" % [h, m, s]
	_feed_time = maxf(_feed_time - delta, 0.0)
	_feed_label.modulate.a = clampf(_feed_time, 0.0, 1.0)
	# Slight flicker + occasional horizontal jump on the tape overlay only.
	_overlay.modulate.a = randf_range(0.82, 1.0)
	_overlay.position.x = randf_range(-3.0, 3.0) if randf() < 0.04 else 0.0


## Portrait phones get a very tall virtual canvas; scale both layers up so text stays readable.
func _fit_screen() -> void:
	var vs: Vector2 = get_viewport().get_visible_rect().size
	var s: float = 1.8 if vs.y > vs.x else 1.0
	for layer: CanvasLayer in [self, _top]:
		layer.scale = Vector2(s, s)
	for r: Control in [_root, _top_root]:
		r.set_anchors_preset(Control.PRESET_TOP_LEFT)
		r.position = Vector2.ZERO
		r.size = vs / s


func set_status(hearts: int, ammo: int, in_car: bool) -> void:
	if hearts != _hearts:
		_hearts = hearts
		_hearts_view.queue_redraw()
	if in_car:
		_ammo_label.text = "DRIVING"
	elif ammo > 0:
		_ammo_label.text = "PISTOL  %02d / 20" % ammo
	else:
		_ammo_label.text = "NO GUN · FIND ONE"


func set_room(text: String) -> void:
	_room_label.text = text


## Big centre message (WASTED, player joined, ...) that fades after a few seconds.
func show_message(text: String, seconds: float = 2.5) -> void:
	_feed_label.text = text
	_feed_time = seconds


func set_hint(text: String) -> void:
	_hint_label.text = text


func set_kills(count: int) -> void:
	_kills_label.text = "KILLS %02d" % count


func set_overlay_visible(on: bool) -> void:
	_overlay.visible = on


func _draw_hearts() -> void:
	for i: int in 3:
		var c := Vector2(18.0 + i * 44.0, 18.0)
		var color: Color = HEART_RED if i < _hearts else HEART_EMPTY
		# Dark outline first so the hearts read on any background.
		_hearts_view.draw_colored_polygon(_heart_points(c, 19.5), Color(0, 0, 0, 0.75))
		_hearts_view.draw_colored_polygon(_heart_points(c, 16.0), color)


static func _heart_points(c: Vector2, r: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i: int in 48:
		var t: float = TAU * float(i) / 48.0
		var x: float = 16.0 * pow(sin(t), 3.0)
		var y: float = 13.0 * cos(t) - 5.0 * cos(2.0 * t) - 2.0 * cos(3.0 * t) - cos(4.0 * t)
		pts.append(c + Vector2(x, -y) * (r / 17.0))
	return pts


func _settings(font: Font, size: int, color: Color, outline: int) -> LabelSettings:
	var ls := LabelSettings.new()
	ls.font = font
	ls.font_size = size
	ls.font_color = color
	if outline > 0:
		ls.outline_size = outline
		ls.outline_color = Color(0.0, 0.0, 0.0, 0.9)
	ls.shadow_color = Color(0.0, 0.0, 0.0, 0.6)
	ls.shadow_offset = Vector2(2.0, 2.0)
	ls.shadow_size = 2
	return ls


func _full_rect(parent: Node) -> Control:
	var c := Control.new()
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(c)
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return c


## anchor: 0..1 point on the parent; pos: top-left of the label relative to it.
func _label(parent: Control, text: String, ls: LabelSettings, anchor: Vector2, pos: Vector2,
		width: float, align: HorizontalAlignment) -> Label:
	var l := Label.new()
	l.text = text
	l.label_settings = ls
	l.horizontal_alignment = align
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.anchor_left = anchor.x
	l.anchor_right = anchor.x
	l.anchor_top = anchor.y
	l.anchor_bottom = anchor.y
	l.offset_left = pos.x
	l.offset_right = pos.x + width
	l.offset_top = pos.y
	l.offset_bottom = pos.y + 40.0
	parent.add_child(l)
	return l
