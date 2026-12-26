extends Control
## Hardware Crack room pause HUD and explicit Leave Room menu.
##
## While the match runs this control only draws the room pause mark (PAUSE or
## the 3-2-1 resume countdown drawn by host_client.gd).  When the room reports
## itself paused - or is stuck waiting for the other player - it also shows an
## interactive menu with Resume and Leave Room.  Mouse/touch input is handled
## here through _gui_input; keyboard and joypad input are forwarded by
## host_client.gd to handle_nav/handle_accept/handle_back.  Leaving only emits
## leave_requested; host_client.gd performs the existing /v1/rooms/leave HTTP
## request and tears the title down so the launcher returns to its lobby.

signal resume_requested
signal leave_requested
signal menu_closed

const PAUSE := 4
const DIGITS := [[], [1, 2], [0, 1, 4, 3, 6], [0, 1, 2, 3, 6]]
const SEGMENTS := [
	Rect2(10, 0, 40, 8),
	Rect2(52, 8, 8, 30),
	Rect2(52, 46, 8, 30),
	Rect2(10, 76, 40, 8),
	Rect2(0, 46, 8, 30),
	Rect2(0, 8, 8, 30),
	Rect2(10, 38, 40, 8),
]
const MARK_SIZE := Vector2(60, 84)
const PANEL_SIZE := Vector2(112, 116)
const BACKGROUND := Color(0.035, 0.075, 0.095, 0.92)
const OUTLINE := Color(0.25, 0.64, 0.77, 0.9)
const SIGNAL := Color(0.76, 0.97, 1.0, 1.0)
const MENU_DIM := Color(0.012, 0.028, 0.042, 0.72)
const MENU_PANEL := Color(0.035, 0.075, 0.095, 0.985)
const MENU_TEXT := Color(0.90, 0.96, 0.98, 1.0)
const MENU_MUTED := Color(0.64, 0.76, 0.82, 1.0)
const DANGER := Color(0.953, 0.49, 0.475, 1.0)
const DANGER_FILL := Color(0.36, 0.10, 0.10, 0.92)
const BUTTON_FILL := Color(0.06, 0.14, 0.18, 0.96)
const BUTTON_FOCUS_FILL := Color(0.10, 0.27, 0.34, 0.98)
const DISABLED_FILL := Color(0.05, 0.08, 0.10, 0.72)
const DISABLED_TEXT := Color(0.44, 0.52, 0.56, 0.9)

enum State { HIDDEN, MENU, CONFIRM, LEAVING, LEFT, ERROR }
enum PauseMode { RUNNING, WAITING, FAILED }

var _mark := 0
var _state := State.HIDDEN
var _mode := PauseMode.RUNNING
var _origin := "hud"
var _focus := 0
var _hover := -1
var _confirm_from := State.HIDDEN
var _error_return := State.MENU
var _error_detail := ""
var _fallback_font: Font

func _ready() -> void:
	_sync_interactive()

func show_mark(value: int) -> void:
	if value == _mark:
		return
	_mark = value
	queue_redraw()

# ---------------------------------------------------------------------------
# Public menu state machine (also exercised by the headless QA harness).
# ---------------------------------------------------------------------------

func current_state() -> int:
	return _state

func state_name() -> String:
	return ["hidden", "menu", "confirm", "leaving", "left", "error"][_state]

func origin() -> String:
	return _origin

func is_menu_visible() -> bool:
	return _state != State.HIDDEN

func is_leaving_or_left() -> bool:
	return _state == State.LEAVING or _state == State.LEFT

func is_error() -> bool:
	return _state == State.ERROR

func is_paused_menu() -> bool:
	return _state == State.MENU and _origin == "hud"

func is_hidden() -> bool:
	return _state == State.HIDDEN

func pause_mode() -> int:
	return _mode

func open_paused() -> void:
	if _state == State.LEAVING or _state == State.LEFT or _state == State.ERROR:
		return
	var fresh := _state == State.HIDDEN
	_origin = "hud"
	_mode = PauseMode.RUNNING
	_state = State.MENU
	if fresh:
		_focus = 0
	_hover = -1
	_normalize_focus()
	_sync_interactive()
	queue_redraw()

func open_waiting() -> void:
	if _state == State.LEAVING or _state == State.LEFT or _state == State.ERROR:
		return
	var fresh := _state == State.HIDDEN
	_origin = "hud"
	_mode = PauseMode.WAITING
	_state = State.MENU
	if fresh:
		_focus = 1
	_hover = -1
	_normalize_focus()
	_sync_interactive()
	queue_redraw()

func open_failed() -> void:
	if _state == State.LEAVING or _state == State.LEFT or _state == State.ERROR:
		return
	var fresh := _state == State.HIDDEN
	_origin = "hud"
	_mode = PauseMode.FAILED
	_state = State.MENU
	if fresh:
		_focus = 1
	_hover = -1
	_normalize_focus()
	_sync_interactive()
	queue_redraw()

## Touch entry (Android virtual pad): open the confirmation dialog directly.
func open_leave_confirm() -> void:
	if _state != State.HIDDEN:
		return
	_origin = "touch"
	_confirm_from = State.HIDDEN
	_state = State.CONFIRM
	_focus = 0
	_hover = -1
	_sync_interactive()
	queue_redraw()

func close_menu() -> void:
	if _state == State.LEAVING or _state == State.LEFT:
		return
	_state = State.HIDDEN
	_hover = -1
	_sync_interactive()
	queue_redraw()

func show_left(detail := "Returning to the room lobby...") -> void:
	_state = State.LEFT
	_error_detail = ""
	_hover = -1
	_sync_interactive()
	queue_redraw()

func show_error(detail: String) -> void:
	_error_detail = detail if not detail.is_empty() else "Room server did not answer."
	_error_return = State.MENU if _origin == "hud" else State.HIDDEN
	_state = State.ERROR
	_focus = 0
	_hover = -1
	_sync_interactive()
	queue_redraw()

## Left/Up = -1, Right/Down = +1.  Returns true when the menu consumed it.
func handle_nav(step: int) -> bool:
	if _state != State.MENU and _state != State.CONFIRM and _state != State.ERROR:
		return false
	var buttons := _buttons()
	if buttons.is_empty():
		return false
	var count := buttons.size()
	var index := _focus
	for _attempt in count:
		index = posmod(index + step, count)
		if buttons[index].enabled:
			break
	if index != _focus:
		_focus = index
		_hover = -1
		queue_redraw()
	return true

func handle_accept() -> bool:
	if _state != State.MENU and _state != State.CONFIRM and _state != State.ERROR:
		return false
	_activate(_focus)
	return true

func handle_back() -> bool:
	match _state:
		State.CONFIRM:
			_cancel_confirm()
			return true
		State.MENU:
			# Back/Start while the match is paused resumes it, like the old HUD.
			if _origin == "hud" and _resume_enabled():
				resume_requested.emit()
			return true
		State.ERROR:
			_back_from_error()
			return true
		State.LEAVING, State.LEFT:
			return true
	return false

func debug_state() -> Dictionary:
	var described := []
	for button in _buttons():
		described.append({"id": button.id, "label": button.label, "enabled": button.enabled})
	return {
		"state": state_name(), "origin": _origin, "mode": _mode, "focus": _focus,
		"hover": _hover, "mark": _mark, "title": _title(), "detail": _detail_lines(),
		"buttons": described, "error": _error_detail,
	}

# ---------------------------------------------------------------------------
# Menu internals
# ---------------------------------------------------------------------------

func _resume_enabled() -> bool:
	return _mode == PauseMode.RUNNING

func _buttons() -> Array:
	match _state:
		State.MENU:
			return [
				{"id": "resume", "label": "Resume", "enabled": _resume_enabled(), "danger": false},
				{"id": "leave", "label": "Leave Room", "enabled": true, "danger": true},
			]
		State.CONFIRM:
			return [
				{"id": "cancel", "label": "Cancel", "enabled": true, "danger": false},
				{"id": "confirm_leave", "label": "Leave Room", "enabled": true, "danger": true},
			]
		State.ERROR:
			return [
				{"id": "retry", "label": "Try Again", "enabled": true, "danger": false},
				{"id": "back", "label": "Back", "enabled": true, "danger": false},
			]
	return []

func _normalize_focus() -> void:
	var buttons := _buttons()
	if buttons.is_empty():
		_focus = 0
		return
	_focus = clampi(_focus, 0, buttons.size() - 1)
	if buttons[_focus].enabled:
		return
	for index in buttons.size():
		if buttons[index].enabled:
			_focus = index
			return

func _activate(index: int) -> void:
	var buttons := _buttons()
	if index < 0 or index >= buttons.size():
		return
	var button: Dictionary = buttons[index]
	if not button.enabled:
		return
	_focus = index
	_hover = -1
	match button.id:
		"resume":
			resume_requested.emit()
		"leave":
			_confirm_from = State.MENU
			_state = State.CONFIRM
			_focus = 0
			queue_redraw()
		"confirm_leave", "retry":
			_state = State.LEAVING
			_hover = -1
			_sync_interactive()
			queue_redraw()
			leave_requested.emit()
		"cancel":
			_cancel_confirm()
		"back":
			_back_from_error()

func _cancel_confirm() -> void:
	if _confirm_from == State.MENU:
		_state = State.MENU
		_confirm_from = State.HIDDEN
		_focus = 1
		_hover = -1
		_normalize_focus()
		queue_redraw()
		return
	_state = State.HIDDEN
	_hover = -1
	_sync_interactive()
	queue_redraw()
	menu_closed.emit()

func _back_from_error() -> void:
	_error_detail = ""
	if _error_return == State.MENU:
		_state = State.MENU
		_error_return = State.MENU
		_focus = 0
		_hover = -1
		_normalize_focus()
		queue_redraw()
		return
	_state = State.HIDDEN
	_hover = -1
	_sync_interactive()
	queue_redraw()
	menu_closed.emit()

func _sync_interactive() -> void:
	var interactive := _state == State.MENU or _state == State.CONFIRM or _state == State.ERROR
	mouse_filter = Control.MOUSE_FILTER_STOP if interactive else Control.MOUSE_FILTER_IGNORE
	if not interactive:
		_hover = -1

func _title() -> String:
	match _state:
		State.MENU:
			match _mode:
				PauseMode.WAITING:
					return "WAITING FOR PLAYER"
				PauseMode.FAILED:
					return "ROOM SYNC INTERRUPTED"
			return "PAUSED"
		State.CONFIRM:
			return "LEAVE ROOM?"
		State.LEAVING:
			return "LEAVING ROOM..."
		State.LEFT:
			return "LEFT ROOM"
		State.ERROR:
			return "COULD NOT LEAVE"
	return ""

func _detail_lines() -> Array:
	match _state:
		State.MENU:
			match _mode:
				PauseMode.WAITING:
					return ["Still waiting for the other player.", "You can leave the room and return to the lobby."]
				PauseMode.FAILED:
					return ["The match cannot continue right now.", "Leave the room to return to the lobby."]
			return ["The match is paused for both players.", "Resume to continue, or leave to return to the lobby."]
		State.CONFIRM:
			return ["You will leave this match and return to the room lobby.", "The current round ends for both players."]
		State.LEAVING:
			return ["Telling the room that you are leaving..."]
		State.LEFT:
			return ["Returning to the lobby..."]
		State.ERROR:
			var detail := _error_detail
			if detail.length() > 64:
				detail = detail.substr(0, 61) + "..."
			return ["You are still in the match.", detail]
	return []

func _ui_scale() -> float:
	if size.x <= 0.0 or size.y <= 0.0:
		return 1.0
	return clampf(minf(size.x / 1280.0, size.y / 720.0), 0.70, 2.50)

func _panel_rect() -> Rect2:
	var scale := _ui_scale()
	var panel_size := Vector2(560.0, 330.0) * scale
	if _state == State.LEAVING or _state == State.LEFT:
		panel_size = Vector2(560.0, 250.0) * scale
	return Rect2((size - panel_size) * 0.5, panel_size)

func _button_rects() -> Array:
	var buttons := _buttons()
	var rects := []
	if buttons.is_empty():
		return rects
	var scale := _ui_scale()
	var panel := _panel_rect()
	var width := 228.0 * scale
	var height := 58.0 * scale
	var gap := 24.0 * scale
	var total := width * buttons.size() + gap * (buttons.size() - 1)
	var left := panel.position.x + (panel.size.x - total) * 0.5
	var top := panel.position.y + panel.size.y - height - 38.0 * scale
	for index in buttons.size():
		rects.append(Rect2(Vector2(left + index * (width + gap), top), Vector2(width, height)))
	return rects

func _button_at(point: Vector2) -> int:
	var buttons := _buttons()
	var rects := _button_rects()
	for index in rects.size():
		if buttons[index].enabled and rects[index].has_point(point):
			return index
	return -1

func _gui_input(event: InputEvent) -> void:
	if _state != State.MENU and _state != State.CONFIRM and _state != State.ERROR:
		return
	if event is InputEventMouseMotion:
		var hovered := _button_at(event.position)
		if hovered != _hover:
			_hover = hovered
			mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if hovered >= 0 else Control.CURSOR_ARROW
			queue_redraw()
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		var picked := _button_at(event.position)
		if picked >= 0:
			_focus = picked
			_activate(picked)
			accept_event()
		else:
			# Swallow clicks on the dimmed backdrop so they cannot reach the board.
			accept_event()

# ---------------------------------------------------------------------------
# Drawing
# ---------------------------------------------------------------------------

func _draw() -> void:
	if _state == State.HIDDEN:
		if _mark == 0:
			return
		_draw_mark()
		return
	draw_rect(Rect2(Vector2.ZERO, size), MENU_DIM)
	var panel := _panel_rect()
	var scale := _ui_scale()
	draw_rect(panel, MENU_PANEL)
	draw_rect(panel, OUTLINE, false, 2.0 * scale)
	draw_rect(Rect2(panel.position + Vector2(0.0, 0.0), Vector2(panel.size.x, 4.0 * scale)), SIGNAL)
	var font := _ui_font()
	var title := _title()
	var title_size := int(round(32.0 * scale))
	var title_width := font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, title_size).x
	var title_color := DANGER if _state == State.CONFIRM or _state == State.ERROR else SIGNAL
	draw_string(font, Vector2(panel.position.x + (panel.size.x - title_width) * 0.5,
		panel.position.y + 66.0 * scale), title, HORIZONTAL_ALIGNMENT_LEFT, -1, title_size, title_color)
	var lines := _detail_lines()
	var detail_size := int(round(21.0 * scale))
	var line_y := panel.position.y + 112.0 * scale
	for line: String in lines:
		var width := font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, detail_size).x
		draw_string(font, Vector2(panel.position.x + (panel.size.x - width) * 0.5, line_y),
			line, HORIZONTAL_ALIGNMENT_LEFT, -1, detail_size, MENU_TEXT if line == lines[0] else MENU_MUTED)
		line_y += 30.0 * scale
	var buttons := _buttons()
	var rects := _button_rects()
	var button_size := int(round(23.0 * scale))
	for index in buttons.size():
		var button: Dictionary = buttons[index]
		var rect: Rect2 = rects[index]
		var enabled: bool = button.enabled
		var focused := index == _focus or index == _hover
		var fill := BUTTON_FILL
		var border := Color(OUTLINE, 0.85)
		var text_color := MENU_TEXT
		if button.danger:
			fill = DANGER_FILL
			border = Color(DANGER, 0.95)
			text_color = Color(1.0, 0.86, 0.85, 1.0)
		if not enabled:
			fill = DISABLED_FILL
			border = Color(OUTLINE, 0.28)
			text_color = DISABLED_TEXT
		elif focused:
			fill = fill.lightened(0.16)
			border = SIGNAL if not button.danger else Color(1.0, 0.78, 0.76, 1.0)
		draw_rect(rect, fill)
		draw_rect(rect, border, false, (3.0 if focused and enabled else 2.0) * scale)
		var label: String = button.label
		var label_width := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, button_size).x
		var baseline := rect.position.y + rect.size.y * 0.5 + font.get_ascent(button_size) * 0.36
		draw_string(font, Vector2(rect.position.x + (rect.size.x - label_width) * 0.5, baseline),
			label, HORIZONTAL_ALIGNMENT_LEFT, -1, button_size, text_color)

func _draw_mark() -> void:
	var center := size * 0.5
	var panel := Rect2(center - PANEL_SIZE / 2, PANEL_SIZE)
	draw_rect(panel, BACKGROUND)
	draw_rect(panel, OUTLINE, false, 2.0)
	var origin := center - MARK_SIZE / 2
	if _mark == PAUSE:
		draw_rect(Rect2(origin + Vector2(8, 10), Vector2(16, 64)), SIGNAL)
		draw_rect(Rect2(origin + Vector2(36, 10), Vector2(16, 64)), SIGNAL)
		return
	for index: int in DIGITS[_mark]:
		var segment: Rect2 = SEGMENTS[index]
		draw_rect(Rect2(origin + segment.position, segment.size), SIGNAL)

func _ui_font() -> Font:
	if _fallback_font == null:
		_fallback_font = ThemeDB.fallback_font
	return _fallback_font

func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		queue_redraw()
