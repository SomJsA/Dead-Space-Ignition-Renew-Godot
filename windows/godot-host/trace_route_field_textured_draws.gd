extends Node3D

const Geometry := preload("res://act13_captured_geometry.gd")
const Shape := preload("res://trace_route_speed_icon.gdshader")
const Emission := preload("res://trace_route_speed_icon_emission.gdshader")
const Opaque := preload("res://trace_route_field_opaque_texture.gdshader")
const QUAD_INDICES := [0, 1, 2, 0, 2, 3]

var _atlases: Array[Texture2D] = []
var _static_meshes: Array[Mesh] = []
var _instances: Array[MeshInstance3D] = []
var _meshes: Dictionary = {}
var _priority := 9
var _emission_shader: Shader

func configure(atlases: Array[Texture2D], static_meshes: Array[Mesh] = [], priority := 9,
		emission_shader: Shader = Emission) -> void:
	_atlases = atlases
	_static_meshes = static_meshes
	_priority = priority
	_emission_shader = emission_shader

func apply_exchange(source: Array, rect: Array) -> bool:
	var count := 0
	if rect.size() == 4 and float(rect[2]) > float(rect[0]) and float(rect[3]) > float(rect[1]):
		for raw in source.slice(0, 64):
			if raw is not Dictionary:
				continue
			var columns: Array = raw.get("pose", {}).get("columns", [])
			var placement: Array = raw.get("uv", [])
			var material_words: Array = raw.get("material", [])
			var atlas := int(raw.get("atlas", 0))
			if (columns.size() != 32 or placement.size() != 6 or material_words.size() != 3
					or atlas < 0 or atlas >= _atlases.size()):
				continue
			var mesh: Mesh
			if _static_meshes.is_empty():
				mesh = _mesh(String(raw.get("vertices", "")))
			else:
				var slot := int(raw.get("mesh", -1))
				if slot >= 0 and slot < _static_meshes.size():
					mesh = _static_meshes[slot]
			if mesh == null:
				continue
			if count == _instances.size():
				_instances.append(_new_icon())
			var icon := _instances[count]
			var mat := icon.material_override as ShaderMaterial
			var is_emission: bool = raw.get("emission", false) == true
			var shader := _emission_shader if is_emission else (Opaque if raw.get("opaque", false) else Shape)
			if mat.shader != shader:
				mat.shader = shader
				mat.render_priority = _priority + int(is_emission)
				mat.set_shader_parameter("use_vertex_tint", not _static_meshes.is_empty())
			mat.set_shader_parameter("source_atlas", _atlases[atlas])
			mat.set_shader_parameter("source_clip", Geometry.projection(columns, 0))
			mat.set_shader_parameter("field_rect", Geometry.vector4(rect))
			mat.set_shader_parameter("uv_rows", Geometry.vectors3([placement.slice(0, 3), placement.slice(3, 6)]))
			mat.set_shader_parameter("source_material", Geometry.vector3(material_words))
			icon.mesh = mesh
			icon.show()
			count += 1
	for index in range(count, _instances.size()):
		_instances[index].hide()
	return count > 0

func _new_icon() -> MeshInstance3D:
	var icon := MeshInstance3D.new()
	icon.material_override = ShaderMaterial.new()
	icon.custom_aabb = AABB(Vector3(-4096, -4096, -4096), Vector3(8192, 8192, 8192))
	icon.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(icon)
	return icon

func _mesh(encoded: String) -> ArrayMesh:
	if encoded.length() != 160:
		return null
	if _meshes.has(encoded):
		return _meshes[encoded]
	var bytes := encoded.hex_decode()
	if bytes.size() != 80:
		return null
	var positions := PackedVector3Array()
	var uv := PackedVector2Array()
	for offset in range(0, 80, 20):
		var position := Vector3(bytes.decode_float(offset), bytes.decode_float(offset + 4), bytes.decode_float(offset + 8))
		var coordinate := Vector2(bytes.decode_half(offset + 16), bytes.decode_half(offset + 18))
		if not position.is_finite() or not coordinate.is_finite():
			return null
		positions.append(position)
		uv.append(coordinate)
	var surfaces := []
	surfaces.resize(Mesh.ARRAY_MAX)
	surfaces[Mesh.ARRAY_VERTEX] = positions
	surfaces[Mesh.ARRAY_TEX_UV] = uv
	surfaces[Mesh.ARRAY_INDEX] = PackedInt32Array(QUAD_INDICES)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surfaces)
	if _meshes.size() >= 48:
		_meshes.erase(_meshes.keys()[0])
	_meshes[encoded] = mesh
	return mesh
