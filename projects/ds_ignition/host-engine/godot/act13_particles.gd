extends RefCounted

const Geometry = preload("res://act13_captured_geometry.gd")
const CAMERA_BYTES := 128
const DRAW_HEADER_BYTES := 20
const FLOATS_PER_INSTANCE := 20
const MAX_DRAWS := 64
const MAX_INSTANCES := 16384
const SHADER_SOURCE := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled, depth_draw_never, BLEND_MODE;
uniform mat4 guest_view;
uniform mat4 guest_projection;
uniform vec2 uv_offset;
uniform sampler2D source_texture : repeat_enable, filter_linear_mipmap;

void vertex() {
	vec4 view_center = guest_view * MODEL_MATRIX[3];
	vec2 corner = VERTEX.xy * INSTANCE_CUSTOM.xy;
	float s = INSTANCE_CUSTOM.z;
	float c = INSTANCE_CUSTOM.w;
	view_center.xy += vec2(corner.x * c - corner.y * s, corner.x * s + corner.y * c);
	vec4 clip = guest_projection * view_center;
	clip.xy += vec2(1.0 / 1280.0, -1.0 / 720.0) * clip.w;
	POSITION = vec4(clip.x, -clip.y, clip.w - 2.0 * clip.z, clip.w);
	UV += uv_offset;
}

void fragment() {
	vec4 texel = texture(source_texture, UV) * COLOR;
	ALBEDO = texel.rgb;
	ALPHA = texel.a;
}
"""

var _viewport: SubViewport
var _quad: ArrayMesh
var _textures := {}
var _shaders: Array[Shader] = []
var _batches: Array[MultiMeshInstance3D] = []

func configure(bundle: String, target: SubViewport, original_pack_sha256: String) -> bool:
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(bundle.path_join("particle-textures.json")))
	if (target.size != Geometry.SIZE or not manifest is Dictionary or manifest.get("schema") != 1
			or manifest.get("pixel_shader") != "E4188C6722825320"
			or manifest.get("pack_sha256") != original_pack_sha256 or not manifest.get("textures") is Array
			or manifest.textures.is_empty()):
		return false
	var textures := {}
	for entry: Variant in manifest.textures:
		if (not entry is Dictionary or not entry.get("file") is String or not entry.get("mips") is float
				or not entry.get("fore_offset") is float):
			return false
		var file: String = entry.file
		var offset := int(entry.fore_offset)
		if file.get_file() != file or offset <= 0 or textures.has(offset):
			return false
		var asset := bundle.path_join(file)
		if FileAccess.get_sha256(asset) != entry.get("dds_sha256"):
			return false
		var texture := Geometry.import_base_texture(asset, int(entry.mips))
		if texture == null:
			return false
		textures[offset] = texture
	_textures = textures
	_viewport = target
	_quad = _billboard()
	for blend in ["blend_mix", "blend_add"]:
		var shader := Shader.new()
		shader.code = SHADER_SOURCE.replace("BLEND_MODE", blend)
		_shaders.append(shader)
	return true

func present(packet: PackedByteArray) -> bool:
	var offset := 4 + CAMERA_BYTES
	if _viewport == null or packet.size() < offset:
		clear()
		return false
	var count := packet.decode_u32(0)
	var view := _projection(packet, 4)
	var projection := _projection(packet, 68)
	if count == 0 or count > MAX_DRAWS or not _finite(view) or not _finite(projection):
		clear()
		return false

	var draws := []
	for index in range(count):
		if offset + DRAW_HEADER_BYTES > packet.size():
			clear()
			return false
		var texture := packet.decode_u32(offset)
		var blend := packet.decode_u32(offset + 4)
		var instances := packet.decode_u32(offset + 8)
		var uv := Vector2(packet.decode_float(offset + 12), packet.decode_float(offset + 16))
		offset += DRAW_HEADER_BYTES
		var end := offset + instances * FLOATS_PER_INSTANCE * 4
		if (not _textures.has(texture) or blend >= _shaders.size() or instances == 0
				or instances > MAX_INSTANCES or not uv.is_finite() or end > packet.size()):
			clear()
			return false
		draws.append([texture, blend, instances, uv, packet.slice(offset, end).to_float32_array()])
		offset = end
	if offset != packet.size():
		clear()
		return false

	for index in range(count):
		var node := _batch(index)
		var draw: Array = draws[index]
		var instance_count: int = draw[2]
		var mesh := node.multimesh
		if mesh.instance_count < instance_count:
			mesh.instance_count = nearest_po2(instance_count)
		var buffer: PackedFloat32Array = draw[4]
		buffer.resize(mesh.instance_count * FLOATS_PER_INSTANCE)
		mesh.buffer = buffer
		mesh.visible_instance_count = instance_count
		var material := node.material_override as ShaderMaterial
		material.shader = _shaders[draw[1]]
		material.set_shader_parameter("source_texture", _textures[draw[0]])
		material.set_shader_parameter("guest_view", view)
		material.set_shader_parameter("guest_projection", projection)
		material.set_shader_parameter("uv_offset", draw[3])
		node.show()
	for index in range(count, _batches.size()):
		_batches[index].hide()
	return true

func clear() -> void:
	for batch in _batches:
		batch.hide()

func _batch(index: int) -> MultiMeshInstance3D:
	if index == _batches.size():
		var node := MultiMeshInstance3D.new()
		node.custom_aabb = AABB(Vector3(-4096, -4096, -4096), Vector3(8192, 8192, 8192))
		var mesh := MultiMesh.new()
		mesh.transform_format = MultiMesh.TRANSFORM_3D
		mesh.use_colors = true
		mesh.use_custom_data = true
		mesh.mesh = _quad
		node.multimesh = mesh
		var material := ShaderMaterial.new()
		material.render_priority = index - MAX_DRAWS
		node.material_override = material
		_viewport.add_child(node)
		_batches.append(node)
	return _batches[index]

static func _billboard() -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(-1, 1, 0), Vector3(1, 1, 0), Vector3(1, -1, 0), Vector3(-1, -1, 0)])
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([
		Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

static func _projection(packet: PackedByteArray, offset: int) -> Projection:
	var columns: Array[Vector4] = []
	for index in range(4):
		var at := offset + index * 16
		columns.append(Vector4(packet.decode_float(at), packet.decode_float(at + 4),
			packet.decode_float(at + 8), packet.decode_float(at + 12)))
	return Projection(columns[0], columns[1], columns[2], columns[3])

static func _finite(matrix: Projection) -> bool:
	return matrix.x.is_finite() and matrix.y.is_finite() and matrix.z.is_finite() and matrix.w.is_finite()
