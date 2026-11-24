extends RefCounted

const SIZE := Vector2i(1280, 720)
const ORIGINAL_SCISSOR := Rect2i(0, 0, 1280, 368)

const CAPTURE_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
uniform mat4 original_clip;
uniform sampler2D original_base : repeat_enable, filter_linear;
uniform bool sample_base = false;
void vertex() {
	vec4 clip = original_clip * vec4(VERTEX, 1.0);
	POSITION = vec4(clip.x, -clip.y, clip.w - 2.0 * clip.z, clip.w);
}
void fragment() {
	ALBEDO = sample_base ? texture(original_base, UV).rgb : vec3(0.92, 0.69, 0.30);
}
"""

static func load_base_bindings(path: String, geometry: Dictionary) -> Dictionary:
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not manifest is Dictionary or manifest.frame != geometry.frame or manifest.pid != geometry.pid \
			or manifest.submission != geometry.submission or manifest.pack_sha256 != geometry.pack_sha256:
		printerr("Texture and geometry receipts do not describe the same source draw segment")
		return {}
	var resources := {}
	for record: Dictionary in manifest.textures:
		var dds: String = path.get_base_dir().path_join(record.file)
		if FileAccess.get_sha256(dds) != record.dds_sha256:
			printerr("Texture hash differs: ", record.file)
			return {}
		resources[record.file] = dds
	var bindings := {}
	for binding: Dictionary in manifest.bindings:
		if binding.slot != 0 or binding.status != "verified_base":
			continue
		var fetch: Array = binding.fetch
		# Unsigned channels, identity swizzle and repeat wrapping.
		if int(fetch[0]) & 0xffffc != 0 or (int(fetch[3]) >> 1) & 0xfff != 0x688:
			continue
		bindings[int(binding.draw_ordinal)] = resources[binding.texture]
	return bindings

static func build(glb_path: String, manifest_path: String, texture_path: String) -> Dictionary:
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(manifest_path))
	if not manifest is Dictionary or FileAccess.get_sha256(glb_path) != manifest.mesh_library_sha256:
		printerr("Geometry manifest does not match GLB")
		return {}
	var bindings := {}
	if not texture_path.is_empty():
		bindings = load_base_bindings(texture_path, manifest)
		if bindings.is_empty():
			return {}
	var state := GLTFState.new()
	var document := GLTFDocument.new()
	if document.append_from_file(glb_path, state) != OK:
		return {}
	var library := document.generate_scene(state)
	if library == null:
		return {}
	var meshes := {}
	for node: MeshInstance3D in library.find_children("*", "MeshInstance3D", true, false):
		meshes[String(node.name)] = node.mesh
	library.free()
	var shader := Shader.new()
	shader.code = CAPTURE_SHADER
	var viewport := SubViewport.new()
	viewport.size = SIZE
	viewport.own_world_3d = true
	viewport.transparent_bg = true
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var camera := Camera3D.new()
	viewport.add_child(camera)
	camera.current = true
	var bounds: Array[Rect2i] = []
	var materials: Array[ShaderMaterial] = []
	var textures := {}
	for record: Dictionary in manifest.instances:
		var draw := int(record.draw_ordinal)
		var mesh: Mesh = meshes.get(record.mesh)
		if mesh == null:
			viewport.free()
			return {}
		if not bindings.is_empty() and (not bindings.has(draw)
				or not (mesh.surface_get_format(0) & Mesh.ARRAY_FORMAT_TEX_UV)):
			continue
		var scissor: Array = record.scissor_xywh
		if Rect2i(scissor[0], scissor[1], scissor[2], scissor[3]) != ORIGINAL_SCISSOR:
			viewport.free()
			return {}
		var instance := MeshInstance3D.new()
		viewport.add_child(instance)
		instance.mesh = mesh
		instance.extra_cull_margin = 10000.0
		var material := ShaderMaterial.new()
		material.shader = shader
		var columns: Array = record.clip_columns
		material.set_shader_parameter("original_clip", Projection(
			vector4(columns[0]), vector4(columns[1]), vector4(columns[2]), vector4(columns[3])))
		if bindings.has(draw):
			var dds: String = bindings[draw]
			if not textures.has(dds):
				var image := Image.new()
				if (image.load_dds_from_buffer(FileAccess.get_file_as_bytes(dds)) != OK
						or (image.is_compressed() and image.decompress() != OK)):
					viewport.free()
					return {}
				textures[dds] = ImageTexture.create_from_image(image)
			material.set_shader_parameter("original_base", textures[dds])
		instance.material_override = material
		materials.append(material)
		var rect: Array = record.projected_xywh
		bounds.append(Rect2i(rect[0], rect[1], rect[2], rect[3]))
	if materials.is_empty():
		viewport.free()
		return {}
	return {"viewport": viewport, "materials": materials, "bounds": bounds,
		"texture_count": textures.size(), "source_frame": int(manifest.frame)}

static func vector4(values: Array) -> Vector4:
	return Vector4(values[0], values[1], values[2], values[3])
