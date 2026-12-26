extends Node2D

const StateFeed = preload("res://act13_state_feed.gd")
const CampaignState = preload("res://hardware_crack_scene_state.gd")
const ACT13_CHANNEL_COUNT := 2
const RAY_COLORS := [Color(0.17, 0.92, 0.32), Color(0.99, 0.26, 0.26), Color(1.0, 1.0, 11.0 / 255.0)]
const MAX_LEGS := 24
const CORE_SIDES := 8
var camera: Projection
var viewport_pixels: Vector2
var projected: Array[PackedVector2Array] = [PackedVector2Array(), PackedVector2Array()]
var core_radius := 0.0
var core_polygons: Array[Array] = []
var _core_world: Array = []
var _core_camera: Projection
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
	_core_world = []
	return true

func apply_update(frame: Dictionary, allow_sparse := false) -> bool:
	return _apply_projected_frame(frame, allow_sparse, MAX_LEGS, camera)

func apply_campaign_update(frame: Dictionary, live_camera: Projection) -> bool:
	if frame.is_empty() or frame.phase != StateFeed.FRAME or frame.emitters.size() > CampaignState.MAX_EMITTERS:
		return false
	var world: Array = [[], [], []]
	for emitter: Dictionary in frame.emitters:
		if emitter.legs.is_empty():
			continue
		var channel: int = emitter.kind
		if channel == CampaignState.PROJECTOR_RAY_KIND:
			channel = emitter.get("projector_material_slot", -1)
			# Older feeds can provide a path without its original material tag.
			if channel == -1:
				continue
		elif channel >= ACT13_CHANNEL_COUNT:
			return false
		if channel < 0 or channel >= world.size() or emitter.legs.size() > CampaignState.MAX_LEGS:
			return false
		for leg: PackedVector3Array in emitter.legs:
			if leg.size() != 2:
				return false
			world[channel].append([leg[0].x, leg[0].y, leg[0].z, leg[1].x, leg[1].y, leg[1].z])
	var grouped := frame.duplicate()
	grouped["world"] = world
	return _apply_projected_frame(grouped, true, CampaignState.MAX_EMITTERS * CampaignState.MAX_LEGS,
		live_camera, RAY_COLORS.size())

func _apply_projected_frame(frame: Dictionary, allow_sparse: bool, max_legs: int,
		projection: Projection, channel_count := ACT13_CHANNEL_COUNT) -> bool:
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
	if not frame.world is Array or frame.world.size() != channel_count:
		return false
	if not _project_world(frame.world, projection, max_legs, allow_sparse):
		return false
	_stream = stream
	_generation = generation
	_epoch = epoch
	_owner = owner
	_scene = scene
	return true

# The room renderer already has validated world-space legs and its own
# presentation sequence. It uses the same projection and core geometry.
func project_room_world(world: Array, live_camera: Projection) -> bool:
	return _project_world(world, live_camera, 1, true)

func _project_world(world: Array, projection: Projection, max_legs: int, allow_sparse: bool) -> bool:
	var points: Array[PackedVector2Array] = []
	for ray: Variant in world:
		if not ray is Array or ray.size() > max_legs or (ray.is_empty() and not allow_sparse):
			return false
		var ray_points := PackedVector2Array()
		for leg: Variant in ray:
			if not leg is Array or leg.size() != 6:
				return false
			for index in [0, 3]:
				var pixel := _project_point_with(projection, Vector3(leg[index], leg[index + 1], leg[index + 2]))
				if not pixel.is_finite():
					return false
				ray_points.append(pixel)
		points.append(ray_points)
	camera = projection
	if projected != points:
		projected = points
		queue_redraw()
	if core_radius > 0.0 and (_core_world != world or _core_camera != camera):
		_update_core(world)
	return true

func _project_point(point: Vector3) -> Vector2:
	return _project_point_with(camera, point)

func _project_point_with(projection: Projection, point: Vector3) -> Vector2:
	var clip := projection * Vector4(point.x, point.y, point.z, 1.0)
	if not clip.is_finite() or clip.w < 0.01:
		return Vector2.INF
	return (Vector2.ONE + Vector2(clip.x, -clip.y) / clip.w) * viewport_pixels * 0.5

func _update_core(world: Array) -> void:
	var polygons: Array[Array] = []
	for ray: Array in world:
		var spans: Array[PackedVector2Array] = []
		for leg: Array in ray:
			var start := Vector3(leg[0], leg[1], leg[2])
			var end := Vector3(leg[3], leg[4], leg[5])
			var hull := _core_silhouette(start, end)
			if not hull.is_empty():
				spans.append(hull)
		polygons.append(spans)
	core_polygons = polygons
	_core_world = world
	_core_camera = camera

func _core_silhouette(start: Vector3, end: Vector3) -> PackedVector2Array:
	if start.is_equal_approx(end):
		return PackedVector2Array()
	var axis := start.direction_to(end)
	var reference := Vector3.BACK if absf(axis.z) < 0.99 else Vector3.RIGHT
	var across := axis.cross(reference).normalized()
	var vertical := across.cross(axis)
	var points := PackedVector2Array()
	for index in range(CORE_SIDES):
		var angle := index * TAU / CORE_SIDES
		var edge := (cos(angle) * across + sin(angle) * vertical) * core_radius
		var a := _project_point(start + edge)
		var b := _project_point(end + edge)
		if not a.is_finite() or not b.is_finite():
			return PackedVector2Array()
		points.append(a)
		points.append(b)
	var hull := Geometry2D.convex_hull(points)
	if hull.size() < 4:
		return PackedVector2Array()
	# The convex hull repeats its first point to close the outline.
	hull.remove_at(hull.size() - 1)
	return hull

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

func core_world() -> Array:
	return _core_world

func clear_rays() -> void:
	projected = [PackedVector2Array(), PackedVector2Array()]
	core_polygons = []
	_core_world = []
	queue_redraw()

func _draw() -> void:
	for index in range(projected.size()):
		if not projected[index].is_empty():
			draw_multiline(projected[index], RAY_COLORS[index], 2.0)
