extends MeshInstance3D

const Geometry := preload("res://act13_captured_geometry.gd")
const Base := preload("res://trace_route_opening_colored_mesh.gdshader")
const Emission := preload("res://trace_route_opening_colored_mesh_emission.gdshader")
const VERTEX_BYTES := 20
var _is_emission := false

func configure(source: Mesh, emission := false, priority := 0, shader: Shader = null) -> void:
	mesh = source
	_is_emission = emission
	var material := ShaderMaterial.new()
	material.shader = shader if shader != null else (Emission if emission else Base)
	material.render_priority = priority
	material_override = material
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	extra_cull_margin = 10000.0
	hide()

func apply_exchange(draw: Dictionary, rect: Array = []) -> bool:
	hide()
	var columns: Array = draw.get("pose", {}).get("columns", [])
	var color: Array = draw.get("color", [])
	if columns.size() != 32 or color.size() != 4:
		return false
	var material := material_override as ShaderMaterial
	material.set_shader_parameter("source_clip", Geometry.projection(columns, 0))
	material.set_shader_parameter("mesh_tint", Geometry.vector4(color))
	material.set_shader_parameter("alpha_reference", float(draw.get("alpha_reference", 0.0)))
	if _is_emission:
		var eye: Array = draw.get("eye", [])
		var fade: Array = draw.get("fade", [])
		if eye.size() != 4 or fade.size() != 2:
			return false
		material.set_shader_parameter("source_model", Geometry.projection(columns, 16))
		material.set_shader_parameter("eye", Geometry.vector4(eye))
		material.set_shader_parameter("fade", Vector2(fade[0], fade[1]))
	else:
		if rect.size() != 4 or float(rect[2]) <= float(rect[0]) or float(rect[3]) <= float(rect[1]):
			return false
		material.set_shader_parameter("field_rect", Geometry.vector4(rect))
	show()
	return true

static func decode_source_mesh(vertex_hex: String, index_hex: String, with_normals := false) -> ArrayMesh:
	if vertex_hex.is_empty() or vertex_hex.length() % (2 * VERTEX_BYTES) != 0 or vertex_hex.length() > 5240:
		return null
	if index_hex.is_empty() or index_hex.length() % 12 != 0 or index_hex.length() > 1260:
		return null

	var raw := vertex_hex.hex_decode()
	var index_bytes := index_hex.hex_decode()
	var little := PackedByteArray()
	little.resize(12)
	var positions := PackedVector3Array()
	var colors := PackedColorArray()
	var normals := PackedVector3Array()
	for offset in range(0, raw.size(), VERTEX_BYTES):
		for word in range(0, little.size(), 4):
			for i in range(4):
				little[word + i] = raw[offset + word + 3 - i]
		var point := Vector3(little.decode_float(0), little.decode_float(4), little.decode_float(8))
		if not point.is_finite():
			return null
		positions.append(point)
		if with_normals:
			var packed := (raw[offset + 12] << 24) | (raw[offset + 13] << 16) | (raw[offset + 14] << 8) | raw[offset + 15]
			normals.append(Vector3(_signed_normal(packed), _signed_normal(packed >> 10),
				_signed_normal(packed >> 20)).normalized())
		colors.append(Color.from_rgba8(raw[offset + 17], raw[offset + 18], raw[offset + 19], raw[offset + 16]))

	var indices := PackedInt32Array()
	for offset in range(0, index_bytes.size(), 2):
		var index := (index_bytes[offset] << 8) | index_bytes[offset + 1]
		if index >= positions.size():
			return null
		indices.append(index)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = positions
	arrays[Mesh.ARRAY_COLOR] = colors
	if with_normals:
		arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

static func _signed_normal(word: int) -> int:
	return ((word & 1023) ^ 512) - 512
