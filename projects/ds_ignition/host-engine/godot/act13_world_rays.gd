extends Node2D

const StateFeed = preload("res://act13_state_feed.gd")
const RAY_COLORS := [Color(0.17, 0.92, 0.32), Color(0.99, 0.26, 0.26)]
const MAX_LEGS := 24
var camera: Projection
var viewport_pixels: Vector2
var projected: Array[PackedVector2Array] = [PackedVector2Array(), PackedVector2Array()]
var _stream := 0
var _generation := 0
var _retired_generation := 0
var _epoch := 0
var _owner := ""
var _scene := ""

func configure_projection(calibration: Dictionary) -> bool:
	var columns = calibration.get("camera")
	var viewport = calibration.get("viewport")
	if not columns is Array or columns.size() != 4 or not viewport is Array or viewport.size() != 2:
		return false
	for value: Variant in viewport:
		if (not value is float and not value is int) or not is_finite(value) or value <= 0 or value > 16384:
			return false
	var projection_columns: Array[Vector4] = []
	for column: Variant in columns:
		if not column is Array or column.size() != 4:
			return false
		for value: Variant in column:
			if (not value is float and not value is int) or not is_finite(value):
				return false
		var vector := Vector4(column[0], column[1], column[2], column[3])
		if not vector.is_finite():
			return false
		projection_columns.append(vector)
	camera = Projection(projection_columns[0], projection_columns[1],
		projection_columns[2], projection_columns[3])
	viewport_pixels = Vector2(viewport[0], viewport[1])
	return true

func apply_update(frame: Dictionary, allow_sparse := false) -> bool:
	if not frame.has_all(["generation", "epoch", "owner", "world"]):
		return false
	var stream := int(frame.get("session", frame.get("pid", 0)))
	var generation := int(frame.generation)
	var epoch := int(frame.epoch)
	var owner := String(frame.owner)
	var scene := String(frame.get("scene", ""))
	if (stream <= 0 or generation <= _retired_generation or generation < _generation
			or epoch <= 0 or owner.is_empty() or (not allow_sparse and scene.is_empty())
			or (_stream != 0 and _stream != stream)
			or (generation == _generation and (epoch <= _epoch or owner != _owner or scene != _scene))):
		return false
	if not frame.world is Array or frame.world.size() != RAY_COLORS.size():
		return false
	var points: Array[PackedVector2Array] = []
	for ray: Variant in frame.world:
		if not ray is Array or ray.size() > MAX_LEGS or (ray.is_empty() and not allow_sparse):
			return false
		var ray_points := PackedVector2Array()
		for leg: Variant in ray:
			if not leg is Array or leg.size() != 6:
				return false
			for index in [0, 3]:
				var world := Vector4(leg[index], leg[index + 1], leg[index + 2], 1.0)
				var clip := camera * world
				if not clip.is_finite() or clip.w < 0.01:
					return false
				var ndc := Vector2(clip.x, -clip.y) / clip.w
				ray_points.append((Vector2.ONE + ndc) * viewport_pixels * 0.5)
		points.append(ray_points)
	if projected != points:
		projected = points
		queue_redraw()
	_stream = stream
	_generation = generation
	_epoch = epoch
	_owner = owner
	_scene = scene
	return true

func update_from_native(event: Dictionary) -> bool:
	if event.is_empty():
		return false
	var session := int(event.session)
	if _stream != session:
		_stream = session
		_generation = 0
		_retired_generation = 0
		_epoch = 0
		_owner = ""
		_scene = ""
		clear_rays()
	match event.phase:
		StateFeed.FRAME:
			return apply_update(event)
		StateFeed.RETIRED:
			_retired_generation = maxi(_retired_generation, int(event.generation))
		StateFeed.WAITING, StateFeed.HIDDEN, StateFeed.CLOSED:
			pass
		_:
			return false
	clear_rays()
	return true

func retire_scene() -> void:
	_retired_generation = _generation
	clear_rays()

func clear_rays() -> void:
	projected = [PackedVector2Array(), PackedVector2Array()]
	queue_redraw()

func _draw() -> void:
	for index in range(projected.size()):
		if not projected[index].is_empty():
			draw_multiline(projected[index], RAY_COLORS[index], 2.0)
