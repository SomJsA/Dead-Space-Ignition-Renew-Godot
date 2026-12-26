extends Control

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

var _mark := 0

func show_mark(value: int) -> void:
	if value == _mark:
		return
	_mark = value
	queue_redraw()

func _draw() -> void:
	if _mark == 0:
		return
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
