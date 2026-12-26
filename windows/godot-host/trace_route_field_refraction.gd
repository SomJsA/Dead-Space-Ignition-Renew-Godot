extends RefCounted

const Guide := preload("res://trace_route_field_refraction.gdshader")
const Geometry := preload("res://act13_captured_geometry.gd")
const GUEST_WIDTH := 640
const COMPACT_WIDTH := 128

var _vertices: PackedVector3Array
var _viewport: SubViewport
var _materials: Array[ShaderMaterial]

func configure(data: Dictionary, atlas: Texture2D) -> bool:
	if atlas == null or not data.has_all(["positions", "colors", "uv", "indices"]):
		return false
	if data.positions.size() != 4 or data.colors.size() != 4 or data.uv.size() != 4 or data.indices.size() != 6:
		return false
	var vertices := PackedVector3Array()
	var colors := PackedColorArray()
	var coordinates := PackedVector2Array()
	for i in range(4):
		var p: Array = data.positions[i]
		var c: Array = data.colors[i]
		var uv: Array = data.uv[i]
		if p.size() != 3 or c.size() != 4 or uv.size() != 2:
			return false
		vertices.append(Geometry.vector3(p))
		colors.append(Color(c[0], c[1], c[2], c[3]))
		coordinates.append(Vector2(uv[0], uv[1]))
	var indices := PackedInt32Array(data.indices)
	for index in indices:
		if index < 0 or index >= vertices.size():
			return false
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = coordinates
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_viewport = SubViewport.new()
	_vertices = vertices
	_viewport.size = Vector2i(2 * GUEST_WIDTH, 360)
	_viewport.transparent_bg = true
	_viewport.own_world_3d = true
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_viewport.add_child(Camera3D.new())
	for lane in range(2):
		var material := ShaderMaterial.new()
		material.shader = Guide
		material.set_shader_parameter("refraction_atlas", atlas)
		material.set_shader_parameter("opacity_pass", lane == 1)
		var instance := MeshInstance3D.new()
		instance.mesh = mesh
		instance.material_override = material
		instance.extra_cull_margin = 10000.0
		_viewport.add_child(instance)
		_materials.append(material)
	return true

func viewport() -> SubViewport:
	return _viewport

func apply_exchange(report: Dictionary) -> Texture2D:
	if not report.has_all(["pose", "uv", "eye", "distance", "opacity", "strength", "alpha_reference"]):
		return null
	var words: Array = report.pose.get("columns", [])
	var uv: Array = report.uv
	if words.size() != 32 or uv.size() != 6 or report.eye.size() != 3 or report.distance.size() != 3:
		return null
	var clip := _projection(words, 0)
	var width := _update_width(clip)
	if width == 0:
		return null
	if _viewport.size.x != 2 * width:
		_viewport.size.x = 2 * width
		for material: ShaderMaterial in _materials:
			material.set_shader_parameter("pane_width", float(width))
	var world := _projection(words, 16)
	var uv_rows := PackedVector3Array([Geometry.vector3(uv.slice(0, 3)), Geometry.vector3(uv.slice(3, 6))])
	for material: ShaderMaterial in _materials:
		material.set_shader_parameter("source_clip", clip)
		material.set_shader_parameter("source_world", world)
		material.set_shader_parameter("uv_rows", uv_rows)
		material.set_shader_parameter("source_eye", Geometry.vector3(report.eye))
		material.set_shader_parameter("distance_parameters", Geometry.vector3(report.distance))
		material.set_shader_parameter("opacity", float(report.opacity))
		material.set_shader_parameter("strength", float(report.strength))
		material.set_shader_parameter("alpha_reference", float(report.alpha_reference))
	_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	return _viewport.get_texture()

func _update_width(clip: Projection) -> int:
	var left := INF
	var right := -INF
	for vertex: Vector3 in _vertices:
		var projected := clip * Vector4(vertex.x, vertex.y, vertex.z, 1.0)
		if not projected.is_finite() or projected.w <= 0.0:
			return GUEST_WIDTH
		var x := (projected.x / projected.w * 0.5 + 0.5) * GUEST_WIDTH
		left = minf(left, x)
		right = maxf(right, x)
	if right <= 0.0 or left >= GUEST_WIDTH:
		return 0
	var boundary := COMPACT_WIDTH - (1 if _viewport.size.x == 2 * COMPACT_WIDTH else 32)
	return COMPACT_WIDTH if right <= boundary else GUEST_WIDTH

func _projection(words: Array, base: int) -> Projection:
	var matrix := Projection()
	for i in range(4):
		var first := base + i * 4
		matrix[i] = Geometry.vector4(words.slice(first, first + 4))
	return matrix
