extends RefCounted

const Geometry = preload("res://act13_captured_geometry.gd")
const SHADER_PAIR := ["0098C512876ECECD", "9C0E10E9D9B88F8B"]
const MESH_FORMAT := Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_COLOR | Mesh.ARRAY_FORMAT_TEX_UV

var _viewport: SubViewport
var _meshes: Dictionary
var _textures: Dictionary
var _lighting: Dictionary
var _frames: Array
var _nodes: Array[MeshInstance3D] = []
var _reflection: Cubemap
var _shader: Shader
var _selected := -1

func configure(directory: String, viewport: SubViewport, reflection: Cubemap) -> bool:
	if _viewport != null or reflection == null:
		return false
	var model := directory.path_join("component-draws.glb")
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(directory.path_join("component-draws.json")))
	if not manifest is Dictionary or manifest.get("schema") != 1 or manifest.get("shader_pair") != SHADER_PAIR \
			or not manifest.has_all(["frames", "meshes", "textures", "materials"]) \
			or not manifest.frames is Array or manifest.frames.is_empty() \
			or not manifest.meshes is Dictionary or not manifest.textures is Dictionary \
			or not manifest.materials is Dictionary or FileAccess.get_sha256(model) != manifest.get("model_sha256"):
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
	_frames = manifest.frames
	return true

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
	while _nodes.size() < draws.size():
		var node := MeshInstance3D.new()
		node.extra_cull_margin = 10000.0
		node.material_override = ShaderMaterial.new()
		_viewport.add_child(node)
		_nodes.append(node)
	for i in draws.size():
		var draw: Dictionary = draws[i]
		var node := _nodes[i]
		var material := node.material_override as ShaderMaterial
		var clip: Array = draw.clip
		Geometry.set_component_lighting(material,
			{"shader": _shader, "reflection": _reflection, "lighting": _lighting[draw.lighting]}, draw)
		material.set_shader_parameter("original_clip", Projection(
			Geometry.vector4(clip[0]), Geometry.vector4(clip[1]), Geometry.vector4(clip[2]), Geometry.vector4(clip[3])))
		material.set_shader_parameter("original_scissor", Geometry.vector4(draw.scissor))
		material.set_shader_parameter("original_base", _textures[draw.texture])
		node.mesh = _meshes[draw.mesh]
		node.show()
	for i in range(draws.size(), _nodes.size()):
		_nodes[i].hide()
	_selected = index
	return true
