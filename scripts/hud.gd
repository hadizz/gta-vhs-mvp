extends CanvasLayer
## Game HUD (kill count, controls hint) plus the camcorder "REC / PLAY" overlay.
## Sits below the VHS layer, so the shader distorts it like burned-in tape text.

const START_SECONDS: int = 30 * 60  # fake clock starts at 00:30:00

var _kills_label: Label
var _hint_label: Label
var _overlay: Control
var _rec_label: Label
var _play_label: Label
var _date_label: Label
var _time_label: Label
var _t: float = 0.0
var _root: Control


func _ready() -> void:
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Menlo", "Monaco", "Courier New", "monospace"])
	font.font_weight = 700

	var big := _settings(font, 30, Color(0.96, 0.96, 0.92))
	var red := _settings(font, 30, Color(1.0, 0.16, 0.12))
	var small := _settings(font, 15, Color(0.92, 0.92, 0.88, 0.85))

	var root := _full_rect(self)
	_root = root
	_overlay = _full_rect(root)

	_rec_label = _label(_overlay, "● REC", red, Vector2(0, 0), Vector2(40, 28), 260.0, HORIZONTAL_ALIGNMENT_LEFT)
	_play_label = _label(_overlay, "PLAY ▶", big, Vector2(1, 0), Vector2(-300, 28), 260.0, HORIZONTAL_ALIGNMENT_RIGHT)
	_date_label = _label(_overlay, "DEC 11 2026", big, Vector2(0, 1), Vector2(40, -112), 400.0, HORIZONTAL_ALIGNMENT_LEFT)
	_time_label = _label(_overlay, "00:30:00", big, Vector2(0, 1), Vector2(40, -74), 400.0, HORIZONTAL_ALIGNMENT_LEFT)

	_kills_label = _label(root, "KILLS 00", big, Vector2(1, 1), Vector2(-340, -74), 300.0, HORIZONTAL_ALIGNMENT_RIGHT)
	_hint_label = _label(root, "WASD move, mouse aim, click shoot, F enter or exit car, F1 toggle VHS, R restart",
		small, Vector2(0.5, 0), Vector2(-400, 70), 800.0, HORIZONTAL_ALIGNMENT_CENTER)


func _process(delta: float) -> void:
	_t += delta
	_fit_portrait()
	_rec_label.visible = fmod(_t, 1.0) < 0.6
	var total: int = START_SECONDS + int(_t)
	var h: int = floori(total / 3600.0)
	var m: int = floori((total % 3600) / 60.0)
	var s: int = total % 60
	_time_label.text = "%02d:%02d:%02d" % [h, m, s]
	# Slight flicker + occasional horizontal jump.
	_overlay.modulate.a = randf_range(0.82, 1.0)
	_overlay.position.x = randf_range(-3.0, 3.0) if randf() < 0.04 else 0.0


## Portrait phones get a very tall virtual canvas; scale the HUD up so text stays readable.
func _fit_portrait() -> void:
	var vs: Vector2 = get_viewport().get_visible_rect().size
	var s: float = 1.8 if vs.y > vs.x else 1.0
	scale = Vector2(s, s)
	_root.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_root.position = Vector2.ZERO
	_root.size = vs / s


func set_hint(text: String) -> void:
	_hint_label.text = text


func set_kills(count: int) -> void:
	_kills_label.text = "KILLS %02d" % count


func set_overlay_visible(on: bool) -> void:
	_overlay.visible = on


func _settings(font: Font, size: int, color: Color) -> LabelSettings:
	var ls := LabelSettings.new()
	ls.font = font
	ls.font_size = size
	ls.font_color = color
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
