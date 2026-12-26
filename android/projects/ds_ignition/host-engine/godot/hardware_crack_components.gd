extends RefCounted

const Geometry = preload("res://act13_captured_geometry.gd")
const BoardPreparation = preload("res://act13_render_preparation.gd")
const SHADER_PAIR := ["0098C512876ECECD", "9C0E10E9D9B88F8B"]
const MESH_FORMAT := Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_COLOR | Mesh.ARRAY_FORMAT_TEX_UV
const PACKET_HEADER := 16
const DRAW_BYTES := 412
const LIGHT_OFFSET := 172
var layout_sha256 := ""
var surface_revision := 0

var _viewport: SubViewport
var _meshes: Dictionary
var _textures: Dictionary
var _lighting: Dictionary
var _catalogue: Dictionary
var _frames: Array
var _nodes: Array[MeshInstance3D] = []
var _reflection: Cubemap
var _shader: Shader
var _selected := -1
var _reflection_layout := PackedInt64Array()
var _live_rows: Array[Dictionary] = []
var _live_materials := {}
var _reported_missing_assets := {}

func configure(directory: String, viewport: SubViewport, reflection: Cubemap,
		reflection_fetch: Array = []) -> bool:
	if _viewport != null or reflection == null:
		return false
	var model := directory.path_join("component-draws.glb")
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(directory.path_join("component-draws.json")))
	if not manifest is Dictionary or manifest.get("schema") != 1 or manifest.get("shader_pair") != SHADER_PAIR \
			or not manifest.has_all(["frames", "meshes", "textures", "materials"]) \
			or not manifest.frames is Array or not manifest.get("live_catalogue", {}) is Dictionary \
			or not manifest.meshes is Dictionary or not manifest.textures is Dictionary \
			or not manifest.materials is Dictionary or FileAccess.get_sha256(model) != manifest.get("model_sha256"):
		return false
	if manifest.frames.is_empty() and (manifest.get("live_catalogue", {}).is_empty() or reflection_fetch.size() != 6):
		return false
	var meshes := Geometry.import_meshes(model)
	for name: String in manifest.meshes:
		var mesh: Mesh = meshes.get(name)
		if mesh == null or mesh.get_surface_count() != 1 or mesh.surface_get_format(0) & MESH_FORMAT != MESH_FORMAT:
			return false
	var textures := {}
	for name: String in manifest.textures:
		var record = manifest.textures[name]
		if name.get_file() != name or not record is Dictionary:
			return false
		var path := directory.path_join(name)
		if FileAccess.get_sha256(path) != record.get("sha256"):
			return false
		var texture := Geometry.import_base_texture(path)
		if texture == null:
			return false
		textures[name] = texture
	_shader = Shader.new()
	_shader.code = Geometry.COMPONENT_SHADER
	_reflection = reflection
	_viewport = viewport
	_meshes = meshes
	_textures = textures
	_lighting = manifest.materials
	_catalogue = manifest.get("live_catalogue", {})
	_frames = manifest.frames
	if reflection_fetch.size() == 6:
		_reflection_layout = PackedInt64Array(reflection_fetch)
		_reflection_layout[1] &= 4095
		_reflection_layout[5] &= 4095
	return true

func prepare_draws(preparation: BoardPreparation) -> void:
	var prepared := {}
	for asset: Dictionary in _catalogue.values():
		var binding := [asset.mesh, asset.texture]
		if prepared.has(binding):
			continue
		prepared[binding] = true
		var mesh: Mesh = _meshes.get(asset.mesh)
		var texture: Texture2D = _textures.get(asset.texture)
		if mesh == null or texture == null:
			continue
		var material := ShaderMaterial.new()
		material.shader = _shader
		material.set_shader_parameter("original_base", texture)
		material.set_shader_parameter("reflection_map", _reflection)
		material.set_shader_parameter("original_world", Projection.IDENTITY)
		material.set_shader_parameter("original_normal_basis", Basis.IDENTITY)
		material.set_shader_parameter("original_scissor", Vector4(0, 0, Geometry.SIZE.x, Geometry.SIZE.y))
		preparation.add_mesh(mesh, material, true)

func clear() -> void:
	for node in _nodes:
		node.hide()
	if not _live_rows.is_empty():
		surface_revision += 1
	_live_rows.clear()
	_live_materials.clear()
	layout_sha256 = ""
	_selected = -1

func apply_live(packet: PackedByteArray, camera_reference: Projection, allow_missing_assets := false) -> bool:
	if packet.size() < PACKET_HEADER or packet.decode_u32(0) != 1 or _reflection_layout.is_empty():
		return false
	var count := packet.decode_u32(4)
	if count < 1 or count > 256 or packet.size() != PACKET_HEADER + count * DRAW_BYTES:
		return false
	var draws: Array[Dictionary] = []
	var materials := {}
	var layout_changed := false
	var surface_changed := false
	for i in count:
		var at := PACKET_HEADER + i * DRAW_BYTES
		var row_bytes := packet.slice(at, at + DRAW_BYTES)
		var slot := draws.size()
		var previous := _live_rows[slot] if slot < _live_rows.size() else {}
		if previous.get("bytes") == row_bytes:
			draws.append(previous)
			materials[previous.light_bytes] = _live_materials[previous.light_bytes]
			continue
		var row := previous.duplicate()
		row["bytes"] = row_bytes
		var identity := row_bytes.slice(0, 36)
		if previous.get("identity") != identity:
			var key := PackedStringArray([str(packet.decode_s32(at))])
			for word in range(1, 9):
				key.append(str(packet.decode_u32(at + word * 4)))
			var asset_key := ",".join(key)
			var asset = _catalogue.get(asset_key)
			if not asset is Dictionary or not _meshes.has(asset.get("mesh")) or not _textures.has(asset.get("texture")):
				if not allow_missing_assets:
					return false
				if not _reported_missing_assets.has(asset_key):
					_reported_missing_assets[asset_key] = true
					push_warning("Hardware Crack room component resources are missing for " + asset_key)
				continue
			row["identity"] = identity
			row["asset"] = asset
			row["mesh"] = _meshes[asset.mesh]
			layout_changed = true
		var reflection := row_bytes.slice(36, 60)
		if previous.get("reflection") != reflection:
			for word in 6:
				if reflection.decode_u32(word * 4) != _reflection_layout[word]:
					return false
			row["reflection"] = reflection
		var model := row_bytes.slice(60, LIGHT_OFFSET)
		if previous.get("model") != model:
			var columns: Array[Vector4] = []
			for reg in 7:
				var value := _vector_at(model, reg * 16)
				if not value.is_finite():
					return false
				columns.append(value)
			row["model"] = model
			row["world"] = Projection(columns[0], columns[1], columns[2], columns[3])
			row["normal"] = Basis(_xyz(columns[4]), _xyz(columns[5]), _xyz(columns[6]))
		if previous.get("mesh") != row.mesh or previous.get("model") != row.model:
			var world: Projection = row.world
			var transform := Transform3D(Basis(_xyz(world.x), _xyz(world.y), _xyz(world.z)), _xyz(world.w))
			row["bounds"] = transform * row.mesh.get_aabb()
			surface_changed = true
		var lights := row_bytes.slice(LIGHT_OFFSET)
		if not materials.has(lights):
			var profile: Dictionary = _live_materials.get(lights, {})
			if profile.is_empty():
				profile = _live_lighting(lights, 0)
				if profile.is_empty():
					return false
			materials[lights] = profile
		row["light_bytes"] = lights
		draws.append(row)

	if draws.is_empty():
		return false
	count = draws.size()
	if count != _live_rows.size():
		layout_changed = true
		surface_changed = true
	# Validate the resolved rows before swapping the visible instance list.
	if _selected != -1:
		clear()
	_prepare_nodes(count)
	for i in count:
		var row: Dictionary = draws[i]
		var previous := _live_rows[i] if i < _live_rows.size() else {}
		if previous.get("bytes") == row.bytes:
			continue
		var node := _nodes[i]
		var material := node.material_override as ShaderMaterial
		if previous.is_empty():
			material.set_shader_parameter("original_scissor", Vector4(0.0, 0.0, Geometry.SIZE.x, Geometry.SIZE.y))
			node.show()
		if previous.get("identity") != row.identity:
			node.mesh = row.mesh
			material.set_shader_parameter("original_base", _textures[row.asset.texture])
		if previous.get("model") != row.model:
			material.set_shader_parameter("original_world", row.world)
			material.set_shader_parameter("original_clip", camera_reference * row.world)
			material.set_shader_parameter("original_normal_basis", row.normal)
		if previous.get("light_bytes") != row.light_bytes:
			var previous_lights: Dictionary = _live_materials.get(previous.get("light_bytes"), {})
			Geometry.set_material_lights(material, materials[row.light_bytes], previous_lights)
	for i in range(count, _nodes.size()):
		_nodes[i].hide()
	_live_rows = draws
	if surface_changed:
		surface_revision += 1
	_live_materials = materials
	if layout_changed:
		var layout := HashingContext.new()
		layout.start(HashingContext.HASH_SHA256)
		for row in draws:
			layout.update(row.identity)
		layout_sha256 = layout.finish().hex_encode()
	_selected = -1
	return true

func receiver_surfaces() -> Array[Dictionary]:
	return _live_rows

static func _live_lighting(packet: PackedByteArray, start: int) -> Dictionary:
	var regs: Array[Vector4] = []
	for index in 15:
		var value := _vector_at(packet, start + index * 16)
		if not value.is_finite():
			return {}
		regs.append(value)
	return {
		"eye": _vector_array(regs[0]), "diffuse_gain": regs[1].x,
		"directional": [_vector_array(regs[2]), _vector_array(regs[3]), _vector_array(regs[4])],
		"directional_colors": [_vector_array(regs[5]), _vector_array(regs[6]), _vector_array(regs[7])],
		"point_positions": [_vector_array(regs[8]), _vector_array(regs[9])],
		"point_scales": [_vector_array(regs[12]), _vector_array(regs[13])],
		"point_colors": [_vector_array(regs[10] * regs[12].w), _vector_array(regs[11] * regs[13].w)],
		"reflection_tint": _vector_array(regs[14]), "specular_exponent": regs[14].w,
	}

static func _vector_at(packet: PackedByteArray, start: int) -> Vector4:
	return Vector4(packet.decode_float(start), packet.decode_float(start + 4),
		packet.decode_float(start + 8), packet.decode_float(start + 12))

static func _vector_array(value: Vector4) -> Array:
	return [value.x, value.y, value.z, value.w]

static func _xyz(value: Vector4) -> Vector3:
	return Vector3(value.x, value.y, value.z)

func select_capture(index: int) -> bool:
	if index < 0 or index >= _frames.size():
		return false
	if index == _selected:
		return true
	var frame = _frames[index]
	if not frame is Dictionary or not frame.get("draws") is Array:
		return false
	var draws: Array = frame.draws
	for draw in draws:
		if not draw is Dictionary or not draw.has_all(["mesh", "texture", "lighting", "world", "clip", "normal_basis", "scissor"]) \
				or not _meshes.has(draw.mesh) or not _textures.has(draw.texture) or not _lighting.has(draw.lighting):
			return false
	clear()
	_present(draws, _lighting)
	_selected = index
	return true

func _prepare_nodes(count: int) -> void:
	while _nodes.size() < count:
		var node := MeshInstance3D.new()
		node.extra_cull_margin = 10000.0
		var material := ShaderMaterial.new()
		material.shader = _shader
		material.set_shader_parameter("reflection_map", _reflection)
		node.material_override = material
		_viewport.add_child(node)
		_nodes.append(node)

func _present(draws: Array, materials: Dictionary) -> void:
	_prepare_nodes(draws.size())
	for i in draws.size():
		var draw: Dictionary = draws[i]
		var node := _nodes[i]
		var material := node.material_override as ShaderMaterial
		var clip: Array = draw.clip
		Geometry.set_component_lighting(material,
			{"shader": _shader, "reflection": _reflection, "lighting": materials[draw.lighting]}, draw)
		material.set_shader_parameter("original_clip", Projection(
			Geometry.vector4(clip[0]), Geometry.vector4(clip[1]), Geometry.vector4(clip[2]), Geometry.vector4(clip[3])))
		material.set_shader_parameter("original_scissor", Geometry.vector4(draw.scissor))
		material.set_shader_parameter("original_base", _textures[draw.texture])
		node.mesh = _meshes[draw.mesh]
		node.show()
	for i in range(draws.size(), _nodes.size()):
		_nodes[i].hide()
