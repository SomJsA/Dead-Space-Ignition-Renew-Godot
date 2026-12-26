extends Node2D
## Publishes touch controls through the hosted XInput pad.
signal changed(buttons: int, stick: Vector2, right_trigger: int, left_trigger: int)
signal skip_requested
## Hardware Crack room: explicit Leave Room touch button (not a pad bit).
signal leave_requested

enum Layout { PAD, STORY, CHASE, VIRUS, LASER, PAUSED }

const UP := 0x0001
const DOWN := 0x0002
const LEFT := 0x0004
const RIGHT := 0x0008
const START := 0x0010
const BACK := 0x0020
const LB := 0x0100
const RB := 0x0200
const A := 0x1000
const B := 0x2000
const X := 0x4000
const Y := 0x8000
const RT := 0x10000
const LT := 0x20000
const SKIP := 0x40000
const LEAVE := 0x80000

const STICK_RADIUS := 48.0
const MIN_HOLD_MS := 105
const MENU_DIRECTION_HOLD_MS := 240
const REVEAL_MS := 4000
const SKIP_MS := 1300
const NEUTRAL := Color("#aec3d2")
const GREEN := Color("#79da8c")
const RED := Color("#f37d79")
const BLUE := Color("#80b4ff")
const AMBER := Color("#f9d57c")
const PAD := [
	["A", A, Vector2(-119, -57), GREEN],
	["B", B, Vector2(-77, -99), RED],
	["X", X, Vector2(-161, -99), BLUE],
	["Y", Y, Vector2(-119, -141), AMBER],
	["RB", RB, Vector2(-161, -196), NEUTRAL],
	["RT", RT, Vector2(-77, -196), NEUTRAL],
]
const DIRECTIONS := [
	["▲", UP, Vector2(0, -30)], ["▼", DOWN, Vector2(0, 30)],
	["◀", LEFT, Vector2(-30, 0)], ["▶", RIGHT, Vector2(30, 0)],
]

var _layout := Layout.PAD
var _story := 0
var _enabled := false
var _revealed_until := 0
var _reveal_touch := -1
var _allow_skip := false
var _allow_leave := false
var _leave_touch := -1
var _skip_touch := -1
var _skip_started := 0
var _skip_progress := 0.0
var _skip_used := false
var _controls: Array[Dictionary] = []
var _touch_buttons: Dictionary[int, int] = {}
var _release_after: Dictionary[int, int] = {}
var _pressed_at: Dictionary[int, int] = {}
var _stick_touch := -1
var _stick := Vector2.ZERO
var _sent_bits := 0
var _sent_stick := Vector2.ZERO
var _size := Vector2.ZERO
var _font: Font
var _has_chinese := false

func _ready() -> void:
	var chinese_font := FontFile.new()
	if FileAccess.file_exists("/system/fonts/NotoSansCJK-Regular.ttc") and chinese_font.load_dynamic_font("/system/fonts/NotoSansCJK-Regular.ttc") == OK:
		_font = chinese_font
	else:
		var system_font := SystemFont.new()
		system_font.font_names = PackedStringArray(["Noto Sans CJK SC", "Microsoft YaHei UI", "sans-serif"])
		_font = system_font
	_has_chinese = ProjectSettings.get_setting("hleig/ui/language", "en") == "zh" and _font.has_char(0x6682)
	get_viewport().size_changed.connect(_resize)
	_resize()
	set_process_input(false)
	set_enabled(false)

func set_enabled(enabled: bool) -> void:
	if _enabled == enabled:
		_sync_visibility()
		return
	_enabled = enabled
	set_process_input(enabled)
	if not enabled:
		clear()
	_sync_visibility()

func set_layout(mode: Layout, story: int = 0, can_skip := false, can_leave := false) -> void:
	if mode != _layout or story != _story:
		_layout = mode
		_story = story
		_revealed_until = 0
		clear()
	elif can_skip == _allow_skip and can_leave == _allow_leave:
		return
	_allow_skip = can_skip
	_allow_leave = can_leave
	if not _allow_skip:
		_cancel_skip()
	_layout_controls()
	_sync_visibility()

func clear() -> void:
	_touch_buttons.clear()
	_release_after.clear()
	_pressed_at.clear()
	_stick_touch = -1
	_reveal_touch = -1
	_leave_touch = -1
	_revealed_until = 0
	_stick = Vector2.ZERO
	_cancel_skip()
	_sync_visibility()
	_publish()

func _resize() -> void:
	_size = get_viewport_rect().size
	_layout_controls()

func _is_minigame() -> bool:
	return _layout in [Layout.CHASE, Layout.VIRUS, Layout.LASER]

func _has_stick() -> bool:
	return _layout in [Layout.PAD, Layout.PAUSED, Layout.CHASE, Layout.VIRUS]

func _stick_center() -> Vector2:
	return Vector2(89, _size.y - 111)

func _sync_visibility() -> void:
	visible = _enabled and (_layout != Layout.STORY or _revealed_until > Time.get_ticks_msec())
	_update_processing()

func _update_processing() -> void:
	set_process(_enabled and (_skip_touch >= 0 or not _release_after.is_empty()
		or (_layout == Layout.STORY and _revealed_until > 0)))

func _label(chinese: String, english: String) -> String:
	return chinese if _has_chinese else english

func _circle(label: String, bit: int, center: Vector2, radius: float, tint := NEUTRAL) -> void:
	_controls.append({"label": label, "bit": bit, "area": Rect2(center - Vector2.ONE * radius,
		Vector2.ONE * radius * 2.0), "tint": tint, "circle": true})

func _action(label: String, bit: int, center: Vector2, width: float, tint := NEUTRAL) -> void:
	var border := Color(tint, 0.78)
	_controls.append({"label": label, "bit": bit, "area": Rect2(center - Vector2(width * 0.5, 21),
		Vector2(width, 42)), "tint": tint, "circle": false,
		"idle_style": _action_style(Color(0.04, 0.09, 0.14, 0.72), border),
		"held_style": _action_style(Color(tint, 0.56), border)})

func _layout_controls() -> void:
	_controls.clear()
	match _layout:
		Layout.CHASE:
			_action(_label("加速", "Boost"), X, _size + Vector2(-70, -151), 105, BLUE)
			_action(_label("防火墙", "Firewall"), Y, _size + Vector2(-70, -101), 105, AMBER)
			_action("DDoS", B, _size + Vector2(-70, -51), 105, RED)
		Layout.VIRUS:
			_action(_label("病毒 Y", "Virus Y"), Y, _size + Vector2(-70, -198), 105, AMBER)
			_action(_label("病毒 X", "Virus X"), X, _size + Vector2(-70, -148), 105, BLUE)
			_action(_label("腐蚀病毒", "Corruption"), A, _size + Vector2(-70, -98), 105, GREEN)
			_action(_label("切换方向", "Direction"), B, _size + Vector2(-70, -48), 105, RED)
			_action(_label("脉冲", "Spike"), RT, Vector2(211, _size.y - 63), 96)
			_action(_label("切换入口", "Next port"), RB, Vector2(211, _size.y - 113), 96)
		Layout.LASER:
			_add_directions(Vector2(92, _size.y - 106), 21.0)
			_action(_label("破除组件", "Crack"), Y, _size + Vector2(-70, -198), 105, AMBER)
			_action(_label("放投影器", "Projector"), X, _size + Vector2(-70, -148), 105, BLUE)
			_action(_label("移除组件", "Remove"), B, _size + Vector2(-70, -98), 105, RED)
			_action(_label("放镜／转向", "Reflector"), A, _size + Vector2(-70, -48), 105, GREEN)
		Layout.STORY:
			_action(_label("返回", "Back"), B, _size + Vector2(-155, -51), 80, RED)
			_action(_label("继续", "Continue"), A, _size + Vector2(-64, -51), 88, GREEN)
		_:
			for button: Array in PAD:
				_circle(button[0], button[1], _size + button[2], 25, button[3])
			_add_directions(Vector2(211, _size.y - 99), 20.0)
			_circle("LB", LB, Vector2(48, _size.y - 195), 21)
			_circle("LT", LT, Vector2(104, _size.y - 195), 21)
			_circle("Back", BACK, Vector2(_size.x * 0.5 - 42, _size.y - 34), 22)
			_circle("Start", START, Vector2(_size.x * 0.5 + 42, _size.y - 34), 22)
	if _is_minigame() or _layout == Layout.PAUSED:
		_action(_label("暂停", "Pause") if _layout != Layout.PAUSED else _label("继续", "Resume"),
			B if _layout == Layout.PAUSED else START, Vector2(_size.x - 62, 38), 88)
	if _layout == Layout.LASER and _allow_leave:
		_action(_label("离开房间", "Leave Room"), LEAVE, Vector2(88, 38), 132, RED)
	if _is_minigame() and _allow_skip:
		_action(_label("长按跳过此谜题", "Hold to skip"), SKIP, Vector2(94, 38), 158, AMBER)
	queue_redraw()

func _add_directions(center: Vector2, radius: float) -> void:
	for direction: Array in DIRECTIONS:
		_circle(direction[0], direction[1], center + direction[2] * (1.25 if radius > 20 else 1.0), radius)

func _draw() -> void:
	if _has_stick():
		var center := _stick_center()
		draw_circle(center, STICK_RADIUS + 2, Color(0.04, 0.09, 0.14, 0.64), true, -1, true)
		draw_arc(center, STICK_RADIUS, 0, TAU, 36, Color(0.76, 0.87, 0.95, 0.65), 1.6, true)
		draw_circle(center + _stick * (STICK_RADIUS - 17), 22, Color(0.64, 0.79, 0.9, 0.38), true, -1, true)
	for button: Dictionary in _controls:
		_draw_control(button)

func _draw_control(button: Dictionary) -> void:
	var box: Rect2 = button.area
	var tint: Color = button.tint
	var bit: int = button.bit
	var selected := (_sent_bits & bit) != 0 or (bit == SKIP and _skip_touch >= 0) or (bit == LEAVE and _leave_touch >= 0)
	var fill := Color(tint, 0.56) if selected else Color(0.04, 0.09, 0.14, 0.72)
	var border := Color(tint, 0.78)
	if button.circle:
		draw_circle(box.get_center(), box.size.x * 0.5, fill, true, -1, true)
		draw_arc(box.get_center(), box.size.x * 0.5 - 1.0, 0, TAU, 32, border, 1.5, true)
	else:
		draw_style_box(button.held_style if selected else button.idle_style, box)
		if bit == SKIP and _skip_progress > 0.0:
			draw_rect(Rect2(box.position + Vector2(8, 34), Vector2((box.size.x - 16) * _skip_progress, 2)), tint)
	var label: String = button.label
	var label_size := 17 if not button.circle or label.length() <= 2 else 14
	var width := _font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, label_size).x
	var baseline := (_font.get_ascent(label_size) - _font.get_descent(label_size)) * 0.5
	draw_string(_font, box.get_center() + Vector2(-width * 0.5, baseline),
		label, HORIZONTAL_ALIGNMENT_LEFT, -1, label_size, Color(tint, 0.98))

func _action_style(fill: Color, border: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.set_corner_radius_all(11)
	style.set_border_width_all(1)
	return style

func _input(event: InputEvent) -> void:
	var used := false
	if event is InputEventScreenTouch:
		used = _press(event.index, event.position) if event.pressed else _release(event.index, event.canceled)
	elif event is InputEventScreenDrag:
		if event.index == _stick_touch:
			_update_stick(event.position)
			used = true
		elif event.index == _skip_touch:
			if _button_at(event.position) != SKIP:
				_cancel_skip()
			used = true
		else:
			used = _touch_buttons.has(event.index) or event.index == _reveal_touch
	if used:
		get_viewport().set_input_as_handled()

func _press(index: int, point: Vector2) -> bool:
	if _layout == Layout.STORY:
		if not visible:
			_reveal_touch = index
			_revealed_until = Time.get_ticks_msec() + REVEAL_MS
			_sync_visibility()
			return true
		_revealed_until = Time.get_ticks_msec() + REVEAL_MS
	var bit := _button_at(point)
	if bit == 0 and _has_stick() and _stick_touch < 0 and point.distance_to(_stick_center()) <= STICK_RADIUS + 7:
		_stick_touch = index
		_update_stick(point)
		return true
	if bit == 0:
		return _layout == Layout.STORY
	if bit == SKIP:
		if _skip_touch < 0:
			_skip_touch = index
			_skip_started = Time.get_ticks_msec()
			_skip_used = false
			_update_processing()
		return true
	if bit == LEAVE:
		# Explicit Leave Room entry for active Hardware Crack room matches.
		# host_client.gd opens the confirmation dialog and disables this pad.
		_leave_touch = index
		queue_redraw()
		leave_requested.emit()
		return true
	if not _touch_buttons.values().has(bit):
		_pressed_at[bit] = Time.get_ticks_msec()
	_touch_buttons[index] = bit
	_release_after.erase(bit)
	_publish()
	return true

func _release(index: int, canceled: bool) -> bool:
	if index == _reveal_touch:
		_reveal_touch = -1
		return true
	if index == _leave_touch:
		_leave_touch = -1
		queue_redraw()
		return true
	if index == _skip_touch:
		if not canceled:
			_finish_skip_hold(Time.get_ticks_msec())
		_cancel_skip()
		return true
	if index == _stick_touch:
		_stick_touch = -1
		_stick = Vector2.ZERO
		_publish()
		return true
	if not _touch_buttons.has(index):
		return false
	var bit := _touch_buttons[index]
	_touch_buttons.erase(index)
	if not _touch_buttons.values().has(bit):
		var menu_direction := _layout in [Layout.PAD, Layout.PAUSED] and (bit & (UP | DOWN | LEFT | RIGHT)) != 0
		var hold_ms := MENU_DIRECTION_HOLD_MS if menu_direction else MIN_HOLD_MS
		var release_at: int = _pressed_at.get(bit, 0) + hold_ms
		if not canceled and Time.get_ticks_msec() < release_at:
			_release_after[bit] = release_at
		_pressed_at.erase(bit)
	_update_processing()
	_publish()
	return true

func _button_at(point: Vector2) -> int:
	for button: Dictionary in _controls:
		var area: Rect2 = button.area
		if button.circle:
			if point.distance_to(area.get_center()) <= area.size.x * 0.5 + 3.0:
				return button.bit
		elif area.grow(3.0).has_point(point):
			return button.bit
	return 0

func _cancel_skip() -> void:
	if _skip_touch < 0:
		return
	_skip_touch = -1
	_skip_progress = 0.0
	_skip_used = false
	queue_redraw()

func _update_stick(point: Vector2) -> void:
	var aim := ((point - _stick_center()) / (STICK_RADIUS - 8)).limit_length()
	var amount := aim.length()
	_stick = aim.normalized() * maxf((amount - 0.12) / 0.88, 0.0)
	_publish()

func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	for bit: int in _release_after.keys():
		if now >= _release_after[bit]:
			_release_after.erase(bit)
	if _skip_touch >= 0 and not _skip_used:
		_skip_progress = clampf(float(now - _skip_started) / SKIP_MS, 0.0, 1.0)
		queue_redraw()
		_finish_skip_hold(now)
	if _layout == Layout.STORY and _revealed_until > 0 and now >= _revealed_until:
		if _touch_buttons.is_empty() and _reveal_touch < 0:
			_revealed_until = 0
			_sync_visibility()
		else:
			_revealed_until = now + MIN_HOLD_MS
	_update_processing()
	_publish()

func _finish_skip_hold(now: int) -> void:
	if _skip_touch < 0 or _skip_used or not _allow_skip or now - _skip_started < SKIP_MS:
		return
	_skip_used = true
	skip_requested.emit()

func _publish() -> void:
	var bits := 0
	for bit: int in _touch_buttons.values():
		bits |= bit
	for bit: int in _release_after.keys():
		bits |= bit
	if bits == _sent_bits and _stick == _sent_stick:
		return
	_sent_bits = bits
	_sent_stick = _stick
	queue_redraw()
	changed.emit(bits & 0xFFFF, _stick, 255 if bits & RT else 0, 255 if bits & LT else 0)
