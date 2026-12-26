extends Control

const ACTOR_COLORS := [Color("fad778"), Color("f88e7d"), Color("80c7fb"), Color("cdaef7"),
	Color("a4df88"), Color("f3a8dd"), Color("91e4d0"), Color("dce881")]
const BACKGROUND := Color("111b24")
const FIELD := Color("566d78")
const OCCUPIED := Color("75aaa5")
const EDGE := Color("344652")
const PORT := Color("e8f1ee")
const LAUNCHER := Color("f0b781")
const HEX_WIDTH := 1.7320508075688772
const NATIVE_ROW_SPACING := HEX_WIDTH * 0.5
const NATIVE_ROW_ORIGIN := 1.0 / HEX_WIDTH

var layout := {}
var latest := {}
var _tile_colors := PackedColorArray()
var _tile_points: Array[PackedVector2Array] = []
var _actor_positions := {}
var _actor_draw_order: Array[Dictionary] = []
var _grid_origin := Vector2.ZERO
var _grid_step := Vector2.ZERO
var _radius := 0.0
var _board := Node2D.new()

func _ready() -> void:
	clip_contents = true
	_board.show_behind_parent = true
	_board.draw.connect(_draw_tiles)
	add_child(_board)
	resized.connect(_rebuild_projection)
	_rebuild_projection()

func configure(board_layout: Dictionary) -> void:
	layout = board_layout.duplicate()
	latest = {}
	_rebuild_projection()

func commit(event: Dictionary) -> bool:
	if layout.is_empty() or event.is_empty() or (not latest.is_empty() and \
			(event.session != latest.session or event.revision <= latest.revision or event.generation < latest.generation)):
		return false
	var tiles_changed: bool = latest.is_empty() or event.get("flags") != latest.get("flags") or \
		event.get("occupancy_a") != latest.get("occupancy_a") or event.get("occupancy_b") != latest.get("occupancy_b")
	latest = event
	if tiles_changed:
		_refresh_tile_colors()
	_refresh_actor_positions()
	queue_redraw()
	return true

func actor_screen_position(actor_id: int) -> Vector2:
	return _actor_positions.get(actor_id, Vector2.INF)

func tile_screen_position(tile: Vector2i) -> Vector2:
	return _screen_from_grid(Vector2(float(tile.x) + 0.5 * float(tile.y & 1), float(tile.y)))

func _screen_from_grid(point: Vector2) -> Vector2:
	# Guest column coordinates increase opposite to the original screen's X axis.
	var last_column := float(layout.get("even_width", 1)) - 1.0
	return _grid_origin + Vector2(last_column - point.x, point.y) * _grid_step

func tile_count() -> int:
	return _tile_points.size()

func _rebuild_projection() -> void:
	_tile_points.clear()
	_radius = 0.0
	if not layout.is_empty() and size.x > 16.0 and size.y > 16.0:
		var width: int = layout.even_width
		var rows: int = layout.rows
		_radius = minf((size.x - 16.0) / (width * HEX_WIDTH), (size.y - 16.0) / (2.0 + 1.5 * (rows - 1)))
		_grid_step = Vector2(HEX_WIDTH, 1.5) * _radius
		_grid_origin = (size - Vector2((width - 1) * _grid_step.x, (rows - 1) * _grid_step.y)) * 0.5
		var hexagon := _hexagon(_radius * 0.94)
		for row in range(rows):
			for column in range(width - (row & 1)):
				var center := tile_screen_position(Vector2i(column, row))
				var vertices := PackedVector2Array()
				for point in hexagon:
					vertices.append(center + point)
				_tile_points.append(vertices)
	_refresh_tile_colors()
	_refresh_actor_positions()
	queue_redraw()

func _hexagon(radius: float) -> PackedVector2Array:
	var half_width := radius * HEX_WIDTH * 0.5
	var half_height := radius * 0.5
	return PackedVector2Array([Vector2(0, -radius), Vector2(half_width, -half_height),
		Vector2(half_width, half_height), Vector2(0, radius), Vector2(-half_width, half_height),
		Vector2(-half_width, -half_height)])

func _refresh_tile_colors() -> void:
	_tile_colors.clear()
	if latest.has("flags"):
		for index in range(latest.flags.size()):
			var flag: int = latest.flags[index]
			var color := FIELD
			if flag == 0xe0:
				color = LAUNCHER
			elif flag == 0x80:
				color = PORT
			elif flag & 0x80:
				color = EDGE
			elif latest.occupancy_a[index] != 0 or latest.occupancy_b[index] != 0:
				color = OCCUPIED
			_tile_colors.append(color)
	_board.queue_redraw()

func _refresh_actor_positions() -> void:
	_actor_positions.clear()
	_actor_draw_order.clear()
	if _radius <= 0.0:
		return
	var placed: Array[Dictionary] = []
	for actor: Dictionary in latest.get("actors", []):
		# Same guest pose axes and origin as the original-coordinate Android preview.
		var point: Vector2 = actor.pose
		var grid_position := Vector2(point.y - 0.5, (point.x - NATIVE_ROW_ORIGIN) / NATIVE_ROW_SPACING)
		_actor_positions[actor.id] = _screen_from_grid(grid_position)
		if actor.tile.x < 0:
			_actor_draw_order.append(actor)
		else:
			placed.append(actor)
	# Keep a placed actor legible when an off-grid effect shares its position.
	_actor_draw_order.append_array(placed)

func _draw_tiles() -> void:
	_board.draw_rect(Rect2(Vector2.ZERO, size), BACKGROUND)
	for i in range(mini(_tile_points.size(), _tile_colors.size())):
		_board.draw_colored_polygon(_tile_points[i], _tile_colors[i])

func _draw() -> void:
	if _radius <= 0.0:
		return
	var panel := Rect2(Vector2.ZERO, size).grow(_radius)
	for actor: Dictionary in _actor_draw_order:
		var center := actor_screen_position(actor.id)
		if panel.has_point(center):
			draw_circle(center, _radius * 0.68, BACKGROUND)
			draw_circle(center, _radius * 0.53, ACTOR_COLORS[actor.group])
	var spike_position := spike_screen_position()
	if panel.has_point(spike_position):
		var spike: PackedFloat32Array = latest.original_spike
		var color := Color(1.0, 0.82, 0.26) if spike[2] > 1.0 else Color(0.85, 0.97, 1.0)
		draw_arc(spike_position, _radius * 0.72, 0.0, TAU, 32, color, 2.0, true)

func spike_screen_position() -> Vector2:
	var spike: PackedFloat32Array = latest.get("original_spike", PackedFloat32Array())
	if spike.size() != 3 or _radius <= 0.0:
		return Vector2.INF
	var grid_position := Vector2(spike[0] - 0.5, (spike[1] - NATIVE_ROW_ORIGIN) / NATIVE_ROW_SPACING)
	return _screen_from_grid(grid_position)

# Software capture for --headless, which uses the dummy graphics driver.
# Uses the same tile polygons and projected actor centers as Canvas drawing.
func export_probe_image() -> Image:
	if size.x < 1.0 or size.y < 1.0:
		return null
	var frame := Image.create_empty(int(size.x), int(size.y), false, Image.FORMAT_RGB8)
	frame.fill(BACKGROUND)
	for i in range(mini(_tile_points.size(), _tile_colors.size())):
		_raster_polygon(frame, _tile_points[i], _tile_colors[i])
	for actor: Dictionary in _actor_draw_order:
		var center := actor_screen_position(actor.id)
		if Rect2(Vector2.ZERO, size).grow(_radius).has_point(center):
			_raster_disc(frame, center, _radius * 0.68, BACKGROUND)
			_raster_disc(frame, center, _radius * 0.53, ACTOR_COLORS[actor.group])
	return frame

func _raster_polygon(frame: Image, points: PackedVector2Array, color: Color) -> void:
	var top := frame.get_height()
	var bottom := 0
	for corner in points:
		top = mini(top, floori(corner.y))
		bottom = maxi(bottom, ceili(corner.y))
	for y in range(maxi(0, top), mini(frame.get_height(), bottom)):
		var left := INF
		var right := -INF
		var row := float(y) + 0.5
		for i in range(points.size()):
			var a := points[i]
			var b := points[(i + 1) % points.size()]
			if (a.y <= row and row < b.y) or (b.y <= row and row < a.y):
				var x := lerpf(a.x, b.x, (row - a.y) / (b.y - a.y))
				left = minf(left, x)
				right = maxf(right, x)
		if left < right:
			_raster_span(frame, y, left, right, color)

func _raster_disc(frame: Image, center: Vector2, radius: float, color: Color) -> void:
	for y in range(maxi(0, floori(center.y - radius)), mini(frame.get_height(), ceili(center.y + radius))):
		var dy := float(y) + 0.5 - center.y
		if absf(dy) < radius:
			var half_width := sqrt(radius * radius - dy * dy)
			_raster_span(frame, y, center.x - half_width, center.x + half_width, color)

func _raster_span(frame: Image, y: int, left: float, right: float, color: Color) -> void:
	var first := maxi(0, ceili(left - 0.5))
	var end := mini(frame.get_width(), ceili(right - 0.5))
	if end > first:
		frame.fill_rect(Rect2i(first, y, end - first, 1), color)
