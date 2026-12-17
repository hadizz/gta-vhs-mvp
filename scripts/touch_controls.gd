extends Control
## On-screen controls for touch devices (mobile web, iOS, Android).
## Left half: floating stick to walk (any direction; the player faces where it walks) or drive.
## Right: FIRE button (hold for auto-fire). Round buttons: CAR (enter/exit, only near a car),
## VHS, restart.
## The controls drive the normal input actions, so player and car code stay unchanged.
## Hidden until the first touch, so desktop players never see it.

signal touch_detected

const STICK_BASE: float = 120.0
const KNOB_BASE: float = 50.0
## Portrait phones get a much taller virtual canvas (stretch aspect "expand"), so UI is scaled up.
const PORTRAIT_SCALE: float = 1.8
const DEADZONE: float = 0.15
const FIRE_RADIUS: float = 95.0
const BASE_COLOR := Color(1.0, 1.0, 1.0, 0.14)
const RING_COLOR := Color(1.0, 1.0, 1.0, 0.45)
const KNOB_COLOR := Color(1.0, 1.0, 1.0, 0.55)
const FIRE_COLOR := Color(1.0, 0.3, 0.25, 0.7)

## Set by main.gd. Typed loosely so restart/reload never leaves a stale typed ref.
var player: Node3D
## CAR button shows only when this is true (near a free car, or driving). Set by main.gd.
var show_car: bool = false
var _release_in: Dictionary = {}  # action -> frames until release (one-shot presses)

var _active: bool = false
var _move_touch: int = -1
var _fire_touch: int = -1
var _move_center: Vector2 = Vector2.ZERO
var _move_vec: Vector2 = Vector2.ZERO
var _pressed: Dictionary = {}  # action -> true, for actions this script is holding
var _buttons: Array[Dictionary] = []
var _s: float = 1.0  # current UI scale
var _stick_r: float = STICK_BASE


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	visible = false


func _input(event: InputEvent) -> void:
	var touch := event as InputEventScreenTouch
	var drag := event as InputEventScreenDrag
	if touch != null:
		if not _active:
			_activate()
		if touch.pressed:
			_on_touch_down(touch.index, touch.position)
		else:
			_on_touch_up(touch.index)
		get_viewport().set_input_as_handled()
	elif drag != null:
		if drag.index == _move_touch:
			_move_vec = _stick_vector(drag.position, _move_center)
		get_viewport().set_input_as_handled()


## A finger lift can get lost (notification, system swipe, app switch): forget every touch,
## or a stuck finger would block a stick or button until reload.
func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT \
			or what == NOTIFICATION_APPLICATION_PAUSED:
		_move_touch = -1
		_fire_touch = -1
		_move_vec = Vector2.ZERO
		for action: Variant in _pressed.keys():
			Input.action_release(action)
		_pressed.clear()


func _process(_delta: float) -> void:
	if not _active:
		return
	for action: Variant in _release_in.keys():
		_release_in[action] = int(_release_in[action]) - 1
		if int(_release_in[action]) <= 0:
			Input.action_release(action)
			_release_in.erase(action)
	_layout_buttons()
	_set_axis("move_left", "move_right", _move_vec.x)
	_set_axis("move_up", "move_down", _move_vec.y)
	_hold("shoot", 1.0, _fire_touch != -1)
	queue_redraw()


## Show the controls now (e.g. the start menu was already used with a finger).
func activate() -> void:
	if not _active:
		_activate()


func _activate() -> void:
	_active = true
	visible = true
	_layout_buttons()
	touch_detected.emit()


func _on_touch_down(index: int, pos: Vector2) -> void:
	for b: Dictionary in _buttons:
		if not _button_on(b):
			continue
		var c: Vector2 = b["center"]
		var r: float = b["radius"]
		if pos.distance_to(c) <= r * 1.2:
			var action: StringName = b["action"]
			if action == &"shoot":
				_fire_touch = index  # held until this finger lifts
			elif action == &"grenade" or action == &"banana":
				Input.action_press(action)  # player.gd reads "just pressed"
				_release_in[action] = 2
			else:
				_tap_action(action)
			return
	if pos.x < size.x * 0.5:
		if _move_touch == -1:
			_move_touch = index
			_move_center = _clamp_center(pos)
			_move_vec = _stick_vector(pos, _move_center)


func _on_touch_up(index: int) -> void:
	if index == _move_touch:
		_move_touch = -1
		_move_vec = Vector2.ZERO
	elif index == _fire_touch:
		_fire_touch = -1


## Keep a stick's base fully on screen.
func _clamp_center(pos: Vector2) -> Vector2:
	var m: float = _stick_r + 10.0
	return Vector2(clampf(pos.x, m, size.x - m), clampf(pos.y, m, size.y - m))


func _stick_vector(pos: Vector2, center: Vector2) -> Vector2:
	return ((pos - center) / _stick_r).limit_length(1.0)


func _set_axis(negative: StringName, positive: StringName, value: float) -> void:
	_hold(negative, -value, value < -DEADZONE)
	_hold(positive, value, value > DEADZONE)


func _hold(action: StringName, strength: float, on: bool) -> void:
	if on:
		Input.action_press(action, clampf(strength, 0.0, 1.0))
		_pressed[action] = true
	elif _pressed.has(action):
		Input.action_release(action)
		_pressed.erase(action)


## One-shot press for actions that main.gd reads in _unhandled_input.
func _tap_action(action: StringName) -> void:
	for on: bool in [true, false]:
		var ev := InputEventAction.new()
		ev.action = action
		ev.pressed = on
		Input.parse_input_event(ev)


func _layout_buttons() -> void:
	var w: float = size.x
	var h: float = size.y
	_s = PORTRAIT_SCALE if h > w else 1.0
	_stick_r = STICK_BASE * _s
	var fire_c: Vector2 = _idle_center(true)
	_buttons = [
		{"label": "FIRE", "action": &"shoot", "center": fire_c, "radius": FIRE_RADIUS * _s},
		{"label": "CAR", "action": &"interact", "center": fire_c - Vector2(0.0, FIRE_RADIUS * _s + 90.0 * _s), "radius": 62.0 * _s},
		{"label": "NADE", "action": &"grenade", "center": fire_c - Vector2(FIRE_RADIUS * _s + 80.0 * _s, 10.0 * _s), "radius": 50.0 * _s},
		{"label": "PEEL", "action": &"banana", "center": fire_c - Vector2(FIRE_RADIUS * _s + 60.0 * _s, FIRE_RADIUS * _s + 50.0 * _s), "radius": 44.0 * _s},
		{"label": "VHS", "action": &"toggle_vhs", "center": Vector2(w * 0.5 - 70.0 * _s, 140.0 * _s), "radius": 40.0 * _s},
		{"label": "R", "action": &"restart", "center": Vector2(w * 0.5 + 70.0 * _s, 140.0 * _s), "radius": 40.0 * _s},
	]


## Idle stick spot: bottom corner, lifted above the HUD's date / kill counter.
func _idle_center(right: bool) -> Vector2:
	var x: float = size.x - _stick_r - 50.0 * _s if right else _stick_r + 50.0 * _s
	return Vector2(x, size.y - _stick_r - 130.0 * _s)


func _draw() -> void:
	var font: Font = get_theme_default_font()
	var left_idle: Vector2 = _idle_center(false)
	var move_c: Vector2 = _move_center if _move_touch != -1 else left_idle
	_draw_stick(move_c, _move_vec, KNOB_COLOR)
	_draw_caption(font, left_idle + Vector2(0.0, _stick_r + 30.0 * _s), "MOVE", _move_touch == -1)
	for b: Dictionary in _buttons:
		if not _button_on(b):
			continue
		var c: Vector2 = b["center"]
		var r: float = b["radius"]
		var held: bool = b["action"] == &"shoot" and _fire_touch != -1
		draw_circle(c, r, FIRE_COLOR if held else BASE_COLOR)
		draw_arc(c, r, 0.0, TAU, 48, RING_COLOR, 3.0, true)
		var fs: int = roundi((30.0 if r > 50.0 * _s else 24.0) * _s)
		var label: String = b["label"]
		draw_string(font, c + Vector2(-r, fs * 0.35), label, HORIZONTAL_ALIGNMENT_CENTER, r * 2.0, fs, Color.WHITE)


func _button_on(b: Dictionary) -> bool:
	match b["action"]:
		&"interact":
			return show_car
		&"grenade":
			return is_instance_valid(player) and int(player.get("grenades")) > 0
		&"banana":
			return is_instance_valid(player) and int(player.get("bananas")) > 0
	return true


func _draw_stick(center: Vector2, vec: Vector2, knob: Color) -> void:
	draw_circle(center, _stick_r, BASE_COLOR)
	draw_arc(center, _stick_r, 0.0, TAU, 64, RING_COLOR, 3.0, true)
	draw_circle(center + vec * _stick_r, KNOB_BASE * _s, knob)


func _draw_caption(font: Font, pos: Vector2, text: String, on: bool) -> void:
	if on:
		draw_string(font, pos + Vector2(-150.0 * _s, 0.0), text, HORIZONTAL_ALIGNMENT_CENTER, 300.0 * _s, roundi(22.0 * _s), RING_COLOR)
