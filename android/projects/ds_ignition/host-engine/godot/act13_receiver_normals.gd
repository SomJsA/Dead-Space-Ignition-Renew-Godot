extends SubViewport

const Geometry = preload("res://act13_captured_geometry.gd")
const BoardLightField = preload("res://act13_board_light_field.gd")
const SurfaceShader = preload("res://act13_receiver_normals.gdshader")

var texture_region := Vector4.ZERO
var _camera := Projection.IDENTITY
var _mask := 0
var _revision := -1
var _draws: Array[MeshInstance3D] = []
var _visible_draws := 0

func configure() -> void:
	size = Vector2i(2, 2)
	transparent_bg = true
	own_world_3d = true
	render_target_update_mode = SubViewport.UPDATE_DISABLED
	var camera := Camera3D.new()
	add_child(camera)
	camera.make_current()
	# Compile the normal shader before the first active receiver can interrupt input.
	var warmup := _add_draw()
	warmup.mesh = QuadMesh.new()
	var material := warmup.material_override as ShaderMaterial
	material.set_shader_parameter("board_camera", Projection.IDENTITY)
	material.set_shader_parameter("source_world", Projection.IDENTITY)
	material.set_shader_parameter("source_normal_basis", Basis.IDENTITY)
	material.set_shader_parameter("crop", Vector4(0.0, 0.0, 1.0, 1.0))
	_visible_draws = 1
	render_target_update_mode = SubViewport.UPDATE_ONCE

func update_surfaces(camera: Projection, active_mask: int, revision: int,
		surfaces: Array[Dictionary]) -> bool:
	var mask := 0 if surfaces.is_empty() else active_mask
	if mask == 0:
		var was_active := texture_region != Vector4.ZERO
		texture_region = Vector4.ZERO
		_mask = 0
		return was_active
	if mask == _mask and revision == _revision and camera == _camera:
		return false
	_mask = mask
	_revision = revision
	_camera = camera
	if not _set_region(_projected_region(camera, mask)):
		return true
	var count := 0
	for surface: Dictionary in surfaces:
		if not _receives_light(surface.bounds, mask):
			continue
		if count == _draws.size():
			_add_draw()
		var draw := _draws[count]
		_bind_surface(draw, surface)
		draw.show()
		count += 1
	for index in range(count, _visible_draws):
		_draws[index].hide()
	_visible_draws = count
	if count == 0:
		texture_region = Vector4.ZERO
	else:
		render_target_update_mode = SubViewport.UPDATE_ONCE
	return true

func update_rail_surface(camera: Projection, surface: Dictionary) -> bool:
	if camera == _camera and texture_region != Vector4.ZERO:
		return false
	_camera = camera
	var margin := Vector3.ONE * BoardLightField.LIGHT_RADIUS
	var start := BoardLightField.RAIL_LIGHT_START.min(BoardLightField.RAIL_LIGHT_END) - margin
	var end := BoardLightField.RAIL_LIGHT_START.max(BoardLightField.RAIL_LIGHT_END) + margin
	var bounds := AABB(start, end - start)
	var corners := PackedVector3Array()
	for corner in 8:
		corners.append(bounds.get_endpoint(corner))
	if _set_region(_projected_bounds(camera, corners)):
		var draw := _draws[0]
		_bind_surface(draw, surface)
		var material := draw.material_override as ShaderMaterial
		material.set_shader_parameter("has_normal_map", true)
		material.set_shader_parameter("normal_map", surface.normal_map)
		render_target_update_mode = SubViewport.UPDATE_ONCE
	return true

func _set_region(rectangle: Rect2i) -> bool:
	if rectangle.size.x < 2 or rectangle.size.y < 2:
		texture_region = Vector4.ZERO
		return false
	size = rectangle.size
	var image_size := Vector2(Geometry.SIZE)
	texture_region = Vector4(rectangle.position.x / image_size.x, rectangle.position.y / image_size.y,
		rectangle.size.x / image_size.x, rectangle.size.y / image_size.y)
	return true

func _bind_surface(draw: MeshInstance3D, surface: Dictionary) -> void:
	draw.mesh = surface.mesh
	var material := draw.material_override as ShaderMaterial
	material.set_shader_parameter("board_camera", _camera)
	material.set_shader_parameter("source_world", surface.world)
	material.set_shader_parameter("source_normal_basis", surface.normal)
	material.set_shader_parameter("crop", texture_region)

func _add_draw() -> MeshInstance3D:
	var draw := MeshInstance3D.new()
	var material := ShaderMaterial.new()
	material.shader = SurfaceShader
	draw.material_override = material
	draw.extra_cull_margin = 10000.0
	add_child(draw)
	_draws.append(draw)
	return draw

static func _projected_region(camera: Projection, mask: int) -> Rect2i:
	var corners := PackedVector3Array()
	var radius := BoardLightField.RECEIVER_RADIUS + BoardLightField.RECEIVER_SPAN.length()
	for index in BoardLightField.RECEIVER_POINTS.size():
		if (mask & (1 << index)) == 0:
			continue
		var center: Vector3 = BoardLightField.RECEIVER_POINTS[index]
		for corner in 8:
			corners.append(center + Vector3(1 if corner & 1 else -1,
				1 if corner & 2 else -1, 1 if corner & 4 else -1) * radius)
	return _projected_bounds(camera, corners)

static func _projected_bounds(camera: Projection, corners: PackedVector3Array) -> Rect2i:
	var first := Vector2.INF
	var last := -Vector2.INF
	var image_size := Vector2(Geometry.SIZE)
	for point in corners:
		var clip := camera * Vector4(point.x, point.y, point.z, 1.0)
		if clip.w <= 0.0:
			return Rect2i()
		var pixel := (Vector2(clip.x, -clip.y) / clip.w * 0.5 + Vector2(0.5, 0.5)) * image_size
		first = first.min(pixel)
		last = last.max(pixel)
	var low := Vector2i((first - Vector2.ONE).floor()).max(Vector2i.ZERO)
	var high := Vector2i((last + Vector2.ONE).ceil()).min(Geometry.SIZE)
	return Rect2i(low, (high - low).max(Vector2i.ZERO))

static func _receives_light(bounds: AABB, mask: int) -> bool:
	var radius := BoardLightField.RECEIVER_RADIUS + BoardLightField.RECEIVER_SPAN.length()
	for index in BoardLightField.RECEIVER_POINTS.size():
		if (mask & (1 << index)) != 0:
			var center: Vector3 = BoardLightField.RECEIVER_POINTS[index]
			if center.distance_squared_to(center.clamp(bounds.position, bounds.end)) <= radius * radius:
				return true
	return false
