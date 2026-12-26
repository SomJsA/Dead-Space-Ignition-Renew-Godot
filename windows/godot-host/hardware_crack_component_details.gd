
extends RefCounted

const Geometry = preload("res://act13_captured_geometry.gd")
const BoardPreparation = preload("res://act13_render_preparation.gd")
const DetailShader = preload("res://hardware_crack_component_details.gdshader")
const NeedleShader = preload("res://hardware_crack_reflective_needle.gdshader")
const StandShader = preload("res://hardware_crack_untextured_stands.gdshader")
const MaterialShaders := [DetailShader, DetailShader, NeedleShader, StandShader]
const HEADER := 16
const STRIDE := 348
const EXTENDED_STRIDE := 408
const LIGHT_OFFSET := 140
const MAX_DRAWS := 128
const LEGACY_STAND_LIBRARY := "86c5b98ca81b61f53c51661631e13842a26babb072e2dc84083eac58632f6443"
const FOURTH_STAND_BINDING := "4,0,2560,384,4254764230,1694313640,1609883773,1082549052,0,0"
const FOURTH_STAND_MESH := "detail_c3cdf9eeee15ee637ff116bc"

var _assets: Dictionary
var _meshes: Dictionary
var _textures := {}
var _draws: Array[MeshInstance3D] = []
var _view: SubViewport
var _previous_rows: Array[PackedByteArray] = []
var _reflection_fetch := PackedInt64Array()
var _reflection: Cubemap
var revision := 0
var draw_count: int:
	get:
		return _previous_rows.size()

func configure(path: String, viewport: SubViewport, pack_sha256: String, reflection_fetch: Array,
		reflection: Cubemap = null) -> bool:
	var model := path.path_join("components.glb")
	var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(path.path_join("wire-catalogue.json")))
	if not manifest is Dictionary or manifest.get("schema") != 1 \
			or not manifest.get("textures") is Dictionary or not manifest.get("assets") is Dictionary \
			or pack_sha256.is_empty() or manifest.get("pack_sha256") != pack_sha256 \
			or FileAccess.get_sha256(model) != manifest.get("glb_sha256"):
		return false
	var meshes := Geometry.import_meshes(model)
	if manifest.glb_sha256 == LEGACY_STAND_LIBRARY and not manifest.assets.has(FOURTH_STAND_BINDING):
		manifest.assets[FOURTH_STAND_BINDING] = {"mesh": FOURTH_STAND_MESH}
	var textures := {}
	for name: String in manifest.textures:
		var record: Variant = manifest.textures[name]
		var texture := path.path_join(name)
		if not record is Dictionary or not record.get("mips") is Array or record.mips.is_empty() \
				or name != name.get_file() or FileAccess.get_sha256(texture) != record.get("sha256"):
			return false
		var pixels := Geometry.import_base_texture(texture, record.mips.size() - 1)
		if pixels == null:
			return false
		textures[name] = pixels
	for key: String in manifest.assets:
		var asset: Variant = manifest.assets[key]
		if not asset is Dictionary or not meshes.has(asset.get("mesh")):
			return false
		if key.begins_with("4,"):
			var mesh: Mesh = meshes[asset.mesh]
			if mesh.get_surface_count() != 1 or (mesh.surface_get_format(0) & Mesh.ARRAY_FORMAT_COLOR) == 0:
				return false
		elif not textures.has(asset.get("texture")):
			return false
	_assets = manifest.assets
	_meshes = meshes
	_textures = textures
	_view = viewport
	_reflection_fetch = PackedInt64Array(reflection_fetch)
	_reflection = reflection
	if _reflection_fetch.size() == 6:
		_reflection_fetch[1] &= 4095
		_reflection_fetch[5] &= 4095
	return true

func prepare_draws(preparation: BoardPreparation) -> void:
	var prepared := {}
	for key: String in _assets:
		var role := key.get_slice(",", 0).to_int()
		if role < 1 or role > MaterialShaders.size():
			continue
		var asset: Dictionary = _assets[key]
		var shader: Shader = MaterialShaders[role - 1]
		var binding := [shader, asset.mesh, asset.get("texture")]
		if prepared.has(binding):
			continue
		prepared[binding] = true
		var material := ShaderMaterial.new()
		material.shader = shader
		if role < 4:
			material.set_shader_parameter("base_map", _textures[asset.texture])
		if role == 3:
			_bind_needle_reflection(material)
		preparation.add_mesh(_meshes[asset.mesh], material, true)

func clear() -> void:
	for index in draw_count:
		_draws[index].hide()
	revision = 0
	_previous_rows.clear()

func present(packet: PackedByteArray, expected: int, camera: Projection) -> bool:
	if packet.size() < HEADER or packet.decode_u64(8) != expected:
		clear()
		return false
	var count := packet.decode_u32(4)
	var version := packet.decode_u32(0)
	var stride := STRIDE if version == 1 else EXTENDED_STRIDE
	if version not in [1, 2] or count > MAX_DRAWS or packet.size() != HEADER + count * stride:
		clear()
		return false
	var rows: Array[Dictionary] = []
	var next_rows: Array[PackedByteArray] = []
	for index in count:
		var start := HEADER + index * stride
		var row_bytes := packet.slice(start, start + stride)
		next_rows.append(row_bytes)
		if index < _previous_rows.size() and row_bytes == _previous_rows[index]:
			rows.append({})
			continue
		var role := packet.decode_u32(start)
		var identity := PackedStringArray([str(role), str(packet.decode_s32(start + 4))])
		for word in range(2, 10):
			identity.append(str(packet.decode_u32(start + 4 * word)))
		var asset: Dictionary = _assets.get(",".join(identity), {})
		if asset.is_empty() or role < 1 or role > MaterialShaders.size() or (role >= 3 and version != 2):
			clear()
			return false
		var transform: Array[Vector4] = []
		var light: Array[Vector4] = []
		for offset in range(40, LIGHT_OFFSET - 4, 16):
			transform.append(_read_vec4(packet, start + offset))
		for reg in 13:
			light.append(_read_vec4(packet, start + LIGHT_OFFSET + reg * 16))
		for value: Vector4 in transform + light:
			if not value.is_finite():
				clear()
				return false
		var v_origin := packet.decode_float(start + (404 if role == 3 else 136))
		if not is_finite(v_origin):
			clear()
			return false
		var row := {"asset": asset, "role": role, "transform": transform, "light": light, "v_origin": v_origin}
		if role == 3:
			if _reflection_fetch.size() != 6:
				clear()
				return false
			for word in 6:
				if packet.decode_u32(start + 348 + 4 * word) != _reflection_fetch[word]:
					clear()
					return false
			row["normal_basis"] = Basis(_read_vec3(packet, start + 104),
				_read_vec3(packet, start + 116), _read_vec3(packet, start + 128))
			row["eye"] = _read_vec3(packet, start + 372)
			row["specular"] = _read_vec4(packet, start + 384)
			row["diffuse_gain"] = packet.decode_float(start + 400)
			if (not row.eye.is_finite() or not row.specular.is_finite()
					or row.specular.w < 0.0 or not is_finite(row.diffuse_gain)):
				clear()
				return false
		elif role == 4:
			row["ambient"] = _read_vec3(packet, start + 372)
			row["tint"] = _read_vec3(packet, start + 384) * packet.decode_float(start + 400)
			if not row.ambient.is_finite() or not row.tint.is_finite():
				clear()
				return false
		rows.append(row)
	for index in count:
		var row := rows[index]
		if row.is_empty():
			continue
		if index == _draws.size():
			var draw := MeshInstance3D.new()
			var material := ShaderMaterial.new()
			draw.material_override = material
			draw.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			draw.extra_cull_margin = 10000.0
			_view.add_child(draw)
			_draws.append(draw)
		var node := _draws[index]
		var transform: Array = row.transform
		var light: Array = row.light
		var world := Projection(transform[0], transform[1], transform[2], transform[3])
		var material: ShaderMaterial = node.material_override
		var shader: Shader = MaterialShaders[row.role - 1]
		if material.shader != shader:
			material.shader = shader
			if row.role == 3:
				_bind_needle_reflection(material)
		var mesh: Mesh = _meshes[row.asset.mesh]
		if node.mesh != mesh:
			node.mesh = mesh
		material.set_shader_parameter("original_clip", camera * world)
		if row.role < 4:
			material.set_shader_parameter("base_map", _textures[row.asset.texture])
			material.set_shader_parameter("v_origin", row.v_origin)
		if row.role == 4:
			material.set_shader_parameter("ambient", row.ambient)
			material.set_shader_parameter("tint", row.tint)
		elif row.role == 3:
			material.set_shader_parameter("world_matrix", world)
			material.set_shader_parameter("normal_basis", row.normal_basis)
			material.set_shader_parameter("eye", row.eye)
			material.set_shader_parameter("specular", row.specular)
			material.set_shader_parameter("diffuse_gain", row.diffuse_gain)
		else:
			material.set_shader_parameter("uv_u", transform[4])
			material.set_shader_parameter("uv_v", transform[5])
			material.set_shader_parameter("vertex_colors", row.role == 2)
			material.set_shader_parameter("base_gain", light[0].y)
		material.set_shader_parameter("directions", PackedVector3Array([_xyz(light[1]),_xyz(light[2]),_xyz(light[3])]))
		material.set_shader_parameter("directional_colors", PackedVector3Array([_xyz(light[4]),_xyz(light[5]),_xyz(light[6])]))
		material.set_shader_parameter("point_positions", PackedVector3Array([_xyz(light[7]),_xyz(light[8])]))
		material.set_shader_parameter("point_scales", PackedVector3Array([_xyz(light[11]),_xyz(light[12])]))
		material.set_shader_parameter("point_colors", PackedVector3Array([
			_xyz(light[9]) * light[11].w, _xyz(light[10]) * light[12].w]))
		node.show()
	for index in range(count, draw_count):
		_draws[index].hide()
	_previous_rows = next_rows
	revision = expected
	return true

func _bind_needle_reflection(material: ShaderMaterial) -> void:
	material.set_shader_parameter("source_reflection", _reflection != null)
	if _reflection != null:
		material.set_shader_parameter("reflection_map", _reflection)

static func _read_vec4(bytes: PackedByteArray, at: int) -> Vector4:
	return Vector4(bytes.decode_float(at), bytes.decode_float(at + 4),
		bytes.decode_float(at + 8), bytes.decode_float(at + 12))

static func _read_vec3(bytes: PackedByteArray, at: int) -> Vector3:
	return Vector3(bytes.decode_float(at), bytes.decode_float(at + 4), bytes.decode_float(at + 8))

static func _xyz(v: Vector4) -> Vector3:
	return Vector3(v.x, v.y, v.z)

