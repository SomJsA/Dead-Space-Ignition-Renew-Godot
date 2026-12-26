extends RefCounted

const Feed = preload("res://act13_state_feed.gd")
const INVALID := Vector2i(-1, -1)
const SIZE := Vector2(1280, 720)
const MAX_MOVE_STEPS := 16
const ACTION_STEPS := 4
const RELEASE_STEPS := 2
const MAX_REQUEST_STEPS := 180
const UP := 0x01
const DOWN := 0x02
const LEFT := 0x04
const RIGHT := 0x08
const PLACE := 0x1000
const REMOVE := -1
const BUTTON_B := 0x2000
const BUTTON_Y := 0x8000
const TOOL_BUTTONS := [PLACE, BUTTON_Y, 0x4000]

var cursor := INVALID
var buttons := 0
var _scene: Array = []
var _epoch := 0
var _target := INVALID
var _action := 0
var _press_cursor := INVALID
var _until := 0
var _deadline := 0

static func pick(pixel: Vector2, camera: Projection, center: Vector3, pitch: Vector2) -> Vector2i:
	if (not Rect2(Vector2.ZERO, SIZE).has_point(pixel) or is_zero_approx(camera.determinant())
			or is_zero_approx(pitch.x) or is_zero_approx(pitch.y)):
		return INVALID
	var ndc := (pixel * 2.0 / SIZE - Vector2.ONE) * Vector2(1, -1)
	var inverse := camera.inverse()
	var near_clip := inverse * Vector4(ndc.x, ndc.y, 0.0, 1.0)
	var far_clip := inverse * Vector4(ndc.x, ndc.y, 0.99, 1.0)
	if (not near_clip.is_finite() or not far_clip.is_finite()
			or is_zero_approx(near_clip.w) or is_zero_approx(far_clip.w)):
		return INVALID
	var near_point := Vector3(near_clip.x, near_clip.y, near_clip.z) / near_clip.w
	var far_point := Vector3(far_clip.x, far_clip.y, far_clip.z) / far_clip.w
	var line := far_point - near_point
	if is_zero_approx(line.z):
		return INVALID
	var ray_fraction := (center.z - near_point.z) / line.z
	if ray_fraction < 0.0:
		return INVALID
	var hit := near_point + line * ray_fraction - center
	var grid := Vector2(hit.x, hit.y) / pitch + Vector2(0.5, 0.5)
	if not Rect2(0, 0, Feed.BOARD_COLUMNS, Feed.BOARD_ROWS).has_point(grid):
		return INVALID
	return Vector2i(grid.floor())

func request(cell: Vector2i, action: int = 0) -> bool:
	if cursor == INVALID or not _on_board(cell) or (action not in [0, REMOVE] and action not in TOOL_BUTTONS):
		return false
	cancel()
	_target = cell
	_action = action
	_deadline = _epoch + MAX_REQUEST_STEPS
	return true

func cancel() -> void:
	if buttons != 0:
		_until = _epoch + RELEASE_STEPS
	buttons = 0
	_target = INVALID
	_action = 0
	_press_cursor = INVALID

func update(event: Dictionary) -> void:
	if (event.phase != Feed.FRAME or event.reason == Feed.COMPLETION_REASON
			or not event.has("board_cells") or event.get("player", -1) != 0):
		cancel()
		cursor = INVALID
		_scene.clear()
		return
	var scene: Array = [event.session, event.generation, event.scene, event.owner]
	if scene != _scene:
		cancel()
		_until = 0
		_scene = scene
	_epoch = event.epoch
	cursor = event.cursor
	if not _on_board(cursor):
		cancel()
		return
	if _target != INVALID and _epoch >= _deadline:
		cancel()
	if buttons != 0:
		var moving := _press_cursor != INVALID
		if _epoch < _until and (not moving or cursor == _press_cursor):
			return
		if moving and cursor == _press_cursor:
			_target = INVALID
			_action = 0
		buttons = 0
		_press_cursor = INVALID
		_until = _epoch + RELEASE_STEPS
		return
	if _target == INVALID or _epoch < _until:
		return
	if _target == cursor:
		if _action != 0 and event.get("latch_timer", 0.0) > 0.0:
			return
		buttons = _action
		if _action == REMOVE:
			var cell: Dictionary = Feed.board_cell(event.board_cells, cursor.y * Feed.BOARD_COLUMNS + cursor.x)
			# The original input consumer checks B for mirrors and type 7, and Y for other removable parts.
			buttons = BUTTON_B if cell.type in [2, 7] else BUTTON_Y
		_until = _epoch + ACTION_STEPS
		_target = INVALID
		_action = 0
		return
	var difference := _target - cursor
	if difference.x != 0:
		buttons = RIGHT if difference.x > 0 else LEFT
	else:
		buttons = DOWN if difference.y > 0 else UP
	_press_cursor = cursor
	_until = _epoch + MAX_MOVE_STEPS

static func _on_board(cell: Vector2i) -> bool:
	return Rect2i(0, 0, Feed.BOARD_COLUMNS, Feed.BOARD_ROWS).has_point(cell)
