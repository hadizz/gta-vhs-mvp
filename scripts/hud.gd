extends CanvasLayer
## Game HUD: hearts, big bullet count, kills, centre messages, player list, your name, and the
## camcorder overlay (REC, PLAY, date, clock). All of it sits under the VHS filter, so the
## filter distorts it like text burned into the tape.

const START_SECONDS: int = 30 * 60  # fake clock starts at 00:30:00
const HEART_RED := Color(1.0, 0.22, 0.25)
const HEART_EMPTY := Color(1.0, 1.0, 1.0, 0.25)

var _top_root: Control
var _root: Control
var _overlay: Control
var _rec_label: Label
var _play_label: Label
var _date_label: Label
var _time_label: Label
var _kills_label: Label
var _name_label: Label
var _car_label: Label
var _gear_label: Label
var _boss_view: Control
var _boss: float = -1.0
var _car_normal: LabelSettings
var _car_hurry: LabelSettings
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

	# Game info, on the same layer (under the filter).
	_top_root = _root
	var big := _settings(font, 30, Color(0.96, 0.96, 0.92), 0)
	var small := _settings(font, 15, Color(0.92, 0.92, 0.88, 0.85), 0)
	var msg := _settings(font, 40, Color(1.0, 0.85, 0.35), 0)
	var ammo := _settings(font, 44, Color(1.0, 0.85, 0.35), 0)

	_hearts_view = Control.new()
	_hearts_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hearts_view.position = Vector2(40, 92)
	_hearts_view.size = Vector2(150, 40)
	_hearts_view.draw.connect(_draw_hearts)
	_top_root.add_child(_hearts_view)
	_ammo_label = _label(_top_root, "", ammo, Vector2(0, 0), Vector2(40, 132), 420.0, HORIZONTAL_ALIGNMENT_LEFT)

	_name_label = _label(_top_root, "", small, Vector2(1, 0), Vector2(-440, 72), 400.0, HORIZONTAL_ALIGNMENT_RIGHT)
	_kills_label = _label(_top_root, "KILLS 00", big, Vector2(1, 1), Vector2(-340, -74), 300.0, HORIZONTAL_ALIGNMENT_RIGHT)
	_gear_label = _label(_top_root, "", small, Vector2(0, 0), Vector2(40, 186), 520.0, HORIZONTAL_ALIGNMENT_LEFT)
	_boss_view = Control.new()
	_boss_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_boss_view.anchor_left = 0.5
	_boss_view.anchor_right = 0.5
	_boss_view.offset_left = -260.0
	_boss_view.offset_right = 260.0
	_boss_view.offset_top = 140.0
	_boss_view.offset_bottom = 176.0
	_boss_view.draw.connect(_draw_boss.bind(font))
	_top_root.add_child(_boss_view)
	_car_normal = _settings(font, 30, Color(0.96, 0.96, 0.92), 0)
	_car_hurry = _settings(font, 30, Color(1.0, 0.35, 0.25), 0)
	_car_label = _label(_top_root, "", _car_normal, Vector2(0.5, 0), Vector2(-300, 100), 600.0, HORIZONTAL_ALIGNMENT_CENTER)
	_room_label = _label(_top_root, "", small, Vector2(0.5, 0), Vector2(-450, 72), 900.0, HORIZONTAL_ALIGNMENT_CENTER)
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


## Portrait phones get a very tall virtual canvas; scale the HUD up so text stays readable.
func _fit_screen() -> void:
	var vs: Vector2 = get_viewport().get_visible_rect().size
	var s: float = 1.8 if vs.y > vs.x else 1.0
	scale = Vector2(s, s)
	_root.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_root.position = Vector2.ZERO
	_root.size = vs / s


func set_status(hearts: int, ammo: int, in_car: bool, gun: String = "", grenades: int = 0, bananas: int = 0) -> void:
	if hearts != _hearts:
		_hearts = hearts
		_hearts_view.queue_redraw()
	# Bullets left, big; nothing when unarmed. Gun name and throwables in small text below.
	_ammo_label.text = "• %d" % ammo if ammo > 0 and not in_car else ""
	var parts: PackedStringArray = []
	if ammo > 0 and gun != "" and not in_car:
		parts.append(gun)
	if grenades > 0:
		parts.append("GRENADE x%d [G]" % grenades)
	if bananas > 0:
		parts.append("BANANA x%d [B]" % bananas)
	_gear_label.text = "  ·  ".join(parts)


## Boss health 0..1; negative hides the bar.
func set_boss(health: float) -> void:
	if not is_equal_approx(health, _boss):
		_boss = health
		_boss_view.queue_redraw()


func _draw_boss(font: Font) -> void:
	if _boss < 0.0:
		return
	var w: float = _boss_view.size.x
	_boss_view.draw_rect(Rect2(0, 14, w, 20), Color(0, 0, 0, 0.6))
	_boss_view.draw_rect(Rect2(3, 17, (w - 6) * clampf(_boss, 0.0, 1.0), 14), Color(0.85, 0.1, 0.15))
	_boss_view.draw_string(font, Vector2(0, 10), "BOSS", HORIZONTAL_ALIGNMENT_CENTER, w, 16, Color(1, 0.8, 0.8))


func set_room(text: String) -> void:
	_room_label.text = text


## Big centre message (WASTED, player joined, ...) that fades after a few seconds.
func show_message(text: String, seconds: float = 2.5) -> void:
	_feed_label.text = text
	_feed_time = seconds


## Driving countdown ("CAR 12") or car cooldown ("NEXT CAR IN 7"); "" hides it.
func set_car_timer(text: String, hurry: bool) -> void:
	_car_label.text = text
	_car_label.label_settings = _car_hurry if hurry else _car_normal


## Your name, top right under PLAY.
func set_player_name(text: String) -> void:
	_name_label.text = text


func set_kills(count: int) -> void:
	_kills_label.text = "KILLS %02d" % count


func set_overlay_visible(on: bool) -> void:
	_overlay.visible = on


func _draw_hearts() -> void:
	for i: int in 3:
		var c := Vector2(18.0 + i * 44.0, 18.0)
		var color: Color = HEART_RED if i < _hearts else HEART_EMPTY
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
