extends RefCounted

const Geometry := preload("res://act13_captured_geometry.gd")
const Surface := preload("res://trace_route_cabinet_progress.gdshader")
const Finish := preload("res://trace_route_cabinet_detail.gdshader")
const Rim := preload("res://trace_route_cabinet_rim.gd")
const LampSource := preload("res://trace_route_cabinet_progress_lamp.gdshaderinc")
const STATE_SIZE := 512
const LAMP_BATCHES := [&"ticks", &"unlit", &"lit"]

var rail: MeshInstance3D
var details: Array[MeshInstance3D] = []
var _lamps: Array[MeshInstance3D] = []
var _state: ImageTexture
var _states: PackedByteArray
var _glow_texture: ImageTexture
var _glow_pixels: PackedFloat32Array
var _slots := {}


func configure(parent: Node, folder: String, rim: Rim, environment: Cubemap,
		upper_join: ShaderMaterial, lower_join: ShaderMaterial) -> bool:
	var prefix := folder.path_join("scene-cabinet-progress")
	var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(prefix + ".json"))
	if not manifest is Dictionary or int(manifest.get("schema", 0)) not in [1, 2] or manifest.get("slots", []).size() != 425:
		return false
	if FileAccess.get_sha256(prefix + ".glb") != manifest.get("mesh"):
		return false
	var meshes := Geometry.import_meshes(prefix + ".glb")
	var atlases := {}
	for key in [&"rail", &"normal", &"ticks", &"unlit", &"lit"]:
		var file := prefix + "-%s.dds" % key
		if FileAccess.get_sha256(file) != manifest.get("atlas", {}).get(key):
			return false
		var image := Geometry.read_dds_image(file)
		if image == null:
			return false
		if not image.has_mipmaps():
			if image.is_compressed() and image.decompress() != OK:
				return false
			if image.generate_mipmaps() != OK:
				return false
		atlases[key] = ImageTexture.create_from_image(image)
	for key in [&"rail", &"ticks", &"unlit", &"lit"]:
		if not meshes.get(key) is Mesh:
			return false
	for index in manifest.slots.size():
		_slots[int(manifest.slots[index])] = index
	if _slots.size() != 425:
		return false
	var rim_material := rim.source_draws[Rim.LEGACY_SLOT].material_override as ShaderMaterial
	var shader := ShaderMaterial.new()
	shader.shader = Surface
	shader.set_shader_parameter("rail_atlas", atlases.rail)
	shader.set_shader_parameter("rail_normal", atlases.normal)
	shader.set_shader_parameter("detail_atlas", rim_material.get_shader_parameter("albedo_atlas"))
	shader.set_shader_parameter("detail_normal", rim_material.get_shader_parameter("normal_atlas"))
	shader.set_shader_parameter("environment_detail", rim_material.get_shader_parameter("environment_detail"))
	shader.set_shader_parameter("environment_low", environment)
	rail = _mesh(parent, meshes.rail, shader)
	_states.resize(STATE_SIZE)
	_state = ImageTexture.create_from_image(Image.create_from_data(STATE_SIZE, 1, false, Image.FORMAT_R8, _states))
	var blend := Shader.new()
	blend.code = LampSource.code.replace("BLEND_MODE", "blend_mix")
	var light := Shader.new()
	light.code = LampSource.code.replace("BLEND_MODE", "blend_add")
	for index in LAMP_BATCHES.size():
		var key: StringName = LAMP_BATCHES[index]
		var material := ShaderMaterial.new()
		material.shader = light if key == &"lit" else blend
		material.render_priority = 42 + index
		material.set_shader_parameter("atlas", atlases[key])
		material.set_shader_parameter("active_meshes", _state)
		material.set_shader_parameter("opacity", 1.0 if key == &"lit" else 0.5)
		_lamps.append(_mesh(parent, meshes[key], material))
	if manifest.schema == 2:
		_bind_details(parent, prefix + "-details.glb", str(manifest.get("details", "")),
			[upper_join, lower_join], environment)
	return true


func bind_bloom(bloom: RefCounted) -> void:
	_glow_pixels.resize(STATE_SIZE * 4)
	var image := Image.create_from_data(STATE_SIZE, 1, false, Image.FORMAT_RGBAF, _glow_pixels.to_byte_array())
	_glow_texture = ImageTexture.create_from_image(image)
	bloom.register_progress(_lamps[2].mesh, _glow_texture)


func present_bloom(draw: Dictionary, bloom: RefCounted) -> void:
	var lamps: Array = draw.get("glow", [])
	var eye: Array = draw.get("glow_eye", [])
	var fade: Array = draw.get("glow_fade", [])
	if lamps.is_empty() or eye.size() != 4 or fade.size() != 2:
		return
	var pixels := PackedFloat32Array()
	pixels.resize(STATE_SIZE * 4)
	for lamp: Array in lamps:
		var slot: int = _slots.get(int(lamp[0]), -1) if lamp.size() == 5 else -1
		if slot < 0:
			continue
		for channel in 4:
			pixels[slot * 4 + channel] = float(lamp[channel + 1])
	if pixels != _glow_pixels:
		_glow_pixels = pixels
		_glow_texture.update(Image.create_from_data(
			STATE_SIZE, 1, false, Image.FORMAT_RGBAF, pixels.to_byte_array()))
	var columns: Array = draw.pose.columns
	bloom.observe_progress(Geometry.projection(columns, 0), Geometry.projection(columns, 16),
		Geometry.vector4(eye), Vector2(fade[0], fade[1]), _glow_pixels)


func present(draw: Dictionary) -> bool:
	var columns: Array = draw.get("pose", {}).get("columns", [])
	var basis: Array = draw.get("basis", [])
	var values: Array = draw.get("material", [])
	if columns.size() != 32 or basis.size() != 12 or values.size() != 64:
		rail.hide()
		for node in _lamps:
			node.hide()
		return false
	var material := rail.material_override as ShaderMaterial
	var clip := Geometry.projection(columns, 0)
	material.set_shader_parameter("source_clip", clip)
	material.set_shader_parameter("source_world", Geometry.projection(columns, 16))
	material.set_shader_parameter("normal_basis", Basis(_vec3(basis, 0), _vec3(basis, 4), _vec3(basis, 8)))
	material.set_shader_parameter("eye", _vec3(values, 0))
	material.set_shader_parameter("ambient", _vec3(values, 4))
	material.set_shader_parameter("light_dirs", PackedVector3Array(
		[_vec3(values, 12), _vec3(values, 16), _vec3(values, 20), _vec3(values, 24)]))
	material.set_shader_parameter("light_colors", PackedVector3Array(
		[_vec3(values, 28), _vec3(values, 32), _vec3(values, 36), _vec3(values, 40)]))
	material.set_shader_parameter("normal_mix", float(values[47]))
	material.set_shader_parameter("detail_mix", Vector2(values[51], values[55]))
	material.set_shader_parameter("grazing_response", Vector2(values[8], values[9]))
	material.set_shader_parameter("grazing_color", Geometry.vector4(values.slice(56, 60)))
	material.set_shader_parameter("reflection_weight", _vec3(values, 60))
	rail.show()
	var next := PackedByteArray()
	next.resize(STATE_SIZE)
	for address in draw.get("lamps", []):
		var index: int = _slots.get(int(address), -1)
		if index >= 0:
			next[index] = 255
	if next != _states:
		_states = next
		_state.update(Image.create_from_data(STATE_SIZE, 1, false, Image.FORMAT_R8, _states))
	for node in _lamps:
		node.material_override.set_shader_parameter("source_clip", clip)
		node.show()
	return true


func _bind_details(parent: Node, file: String, digest: String, joins: Array[ShaderMaterial],
		environment: Cubemap) -> void:
	if digest.length() != 64 or FileAccess.get_sha256(file) != digest:
		return
	var meshes := Geometry.import_meshes(file)
	if meshes.size() != 11 or joins[0] == null or joins[1] == null:
		return
	for slot in 11:
		if not meshes.get("detail_%d" % slot) is Mesh:
			return
	for slot in 11:
		var material: ShaderMaterial
		if slot < 2:
			material = joins[slot].duplicate() as ShaderMaterial
			material.set_shader_parameter("source_scissor", Vector4(0, 0, 1280, 720))
		else:
			material = ShaderMaterial.new()
			material.shader = Finish
			material.set_shader_parameter("environment_map", environment)
		details.append(_mesh(parent, meshes["detail_%d" % slot], material))


func present_details(rows: Array) -> bool:
	for detail in details:
		detail.hide()
	var visible := false
	for row: Dictionary in rows:
		var slot := int(row.get("slot", -1))
		var columns: Array = row.get("pose", {}).get("columns", [])
		var basis: Array = row.get("basis", [])
		var values: Array = row.get("material", [])
		if (slot < 0 or slot >= details.size() or columns.size() != 32 or basis.size() != 12
				or values.size() != 48):
			continue
		var node := details[slot]
		var material := node.material_override as ShaderMaterial
		material.set_shader_parameter("source_clip", Geometry.projection(columns, 0))
		material.set_shader_parameter("source_world", Geometry.projection(columns, 16))
		material.set_shader_parameter("source_normal_basis",
			Basis(_vec3(basis, 0), _vec3(basis, 4), _vec3(basis, 8)))
		material.set_shader_parameter("eye", _vec3(values, 0))
		if slot >= 2:
			material.set_shader_parameter("ambient", _vec3(values, 4))
			material.set_shader_parameter("light_dirs", PackedVector3Array(
				[_vec3(values, 8), _vec3(values, 12), _vec3(values, 16), _vec3(values, 20)]))
			material.set_shader_parameter("light_colors", PackedVector3Array(
				[_vec3(values, 24), _vec3(values, 28), _vec3(values, 32), _vec3(values, 36)]))
			material.set_shader_parameter("tint_scale", _vec3(values, 40))
			material.set_shader_parameter("reflection_scale", _vec3(values, 44))
		node.show()
		visible = true
	return visible


func _mesh(parent: Node, mesh: Mesh, material: ShaderMaterial) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.extra_cull_margin = 10000.0
	node.hide()
	parent.add_child(node)
	return node


func _vec3(values: Array, index: int) -> Vector3:
	return Vector3(values[index], values[index + 1], values[index + 2])
