extends RefCounted

const SIZE := Vector2i(1280, 720)
const STRIP_SCISSORS := [Rect2i(0, 0, 1280, 368), Rect2i(0, 368, 1280, 352)]

const CAPTURE_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
global uniform mat4 act13_camera_delta;
uniform mat4 original_clip;
uniform vec4 original_scissor;
uniform sampler2D original_base : repeat_enable, filter_linear;
uniform bool sample_base = false;
uniform bool apply_model_matrix = false;
varying vec4 projected_clip;
void vertex() {
	vec4 point = vec4(VERTEX, 1.0);
	vec4 clip = act13_camera_delta * (original_clip * (apply_model_matrix ? MODEL_MATRIX * point : point));
	POSITION = vec4(clip.x, -clip.y, clip.w - 2.0 * clip.z, clip.w);
	projected_clip = clip;
}
void fragment() {
	vec2 pixel = (projected_clip.xy / projected_clip.w * vec2(0.5, -0.5) + 0.5) * vec2(1280.0, 720.0);
	if (any(lessThan(pixel, original_scissor.xy)) || any(greaterThanEqual(pixel, original_scissor.zw))) {
		discard;
	}
	ALBEDO = sample_base ? texture(original_base, UV).rgb : vec3(0.92, 0.69, 0.30);
}
"""

static func load_base_bindings(path: String, geometry: Dictionary) -> Dictionary:
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not manifest is Dictionary or manifest.frame != geometry.frame or manifest.pid != geometry.pid \
			or manifest.pack_sha256 != geometry.pack_sha256 \
			or manifest.get("submission") != geometry.get("submission") \
			or manifest.get("submissions") != geometry.get("submissions") \
			or manifest.get("capture_sha256") != geometry.get("capture_sha256"):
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
		var id := Vector2i(int(binding.get("strip", 0)), int(binding.draw_ordinal))
		bindings[id] = resources[binding.texture]
	return bindings

static func import_meshes(glb_path: String) -> Dictionary:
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
	return meshes

static func import_base_texture(path: String, expected_mipmaps := -1) -> ImageTexture:
	var image := Image.new()
	if (image.load_dds_from_buffer(FileAccess.get_file_as_bytes(path)) != OK
			or (image.is_compressed() and image.decompress() != OK)):
		return null
	if expected_mipmaps >= 0 and image.get_mipmap_count() != expected_mipmaps:
		return null
	return ImageTexture.create_from_image(image)

static func load_backdrop(path: String) -> Dictionary:
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(path.path_join("backdrop-manifest.json")))
	if not manifest is Dictionary or not manifest.has_all(["frame", "backdrop_sha256", "dimensions"]) \
			or not manifest.dimensions is Array or manifest.dimensions.size() != 2 \
			or manifest.dimensions[0] != SIZE.x or manifest.dimensions[1] != SIZE.y or int(manifest.frame) <= 0:
		return {}
	var image_path := path.path_join("original-backdrop.png")
	if FileAccess.get_sha256(image_path) != manifest.backdrop_sha256:
		return {}
	var image := Image.new()
	if image.load_png_from_buffer(FileAccess.get_file_as_bytes(image_path)) != OK or image.get_size() != SIZE:
		return {}
	var backdrop := TextureRect.new()
	backdrop.texture = ImageTexture.create_from_image(image)
	backdrop.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	backdrop.show_behind_parent = true
	return {"node": backdrop, "frame": int(manifest.frame)}

static func load_camera_reference(root: String) -> Dictionary:
	var path := root.path_join("camera-reference.json")
	if not FileAccess.file_exists(path):
		return {}
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not data is Dictionary or data.get("schema") != 1 or not data.get("sha256") is Dictionary:
		return {}
	for file in ["geometry-manifest.json", "texture-manifest.json", "mirror/mirror-manifest.json",
			"receivers/receiver-optics.json", "hud/hud-tools.json"]:
		var expected: String = data.sha256.get(file, "")
		if expected.length() != 64 or FileAccess.get_sha256(root.path_join(file)) != expected:
			return {}
	var columns = data.get("reference")
	if not columns is Array or columns.size() != 4:
		return {}
	for column in columns:
		if not column is Array or column.size() != 4:
			return {}
		for value in column:
			if not (value is float or value is int) or not is_finite(value):
				return {}
	var reference := Projection(vector4(columns[0]), vector4(columns[1]),
		vector4(columns[2]), vector4(columns[3]))
	if absf(reference.determinant()) < 0.000001:
		return {}
	var draws = data.get("wide_draw_ordinals")
	var rect = data.get("hud_rect")
	if not draws is Array or draws.is_empty() or not rect is Array or rect.size() != 4:
		return {}
	var hud_rect := Rect2i(rect[0], rect[1], rect[2], rect[3])
	if not hud_rect.has_area() or not Rect2i(Vector2i.ZERO, SIZE).encloses(hud_rect):
		return {}
	var wide_draws := {}
	for ordinal in draws:
		wide_draws[int(ordinal)] = true
	var result := {"inverse": reference.inverse(), "wide_draws": wide_draws, "hud_rect": hud_rect}
	var cabinet_region = data.get("cabinet_rect")
	if cabinet_region is Array and cabinet_region.size() == 4:
		var cabinet := Rect2i(cabinet_region[0], cabinet_region[1], cabinet_region[2], cabinet_region[3])
		if cabinet.has_area() and Rect2i(Vector2i.ZERO, SIZE).encloses(cabinet) \
				and FileAccess.get_sha256(root.path_join("cabinet/cabinet.json")) == data.sha256.get("cabinet/cabinet.json", ""):
			result["cabinet_rect"] = cabinet
	return result

static func build(glb_path: String, manifest_path: String, texture_path: String,
		wide_draws: Dictionary = {}) -> Dictionary:
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(manifest_path))
	if not manifest is Dictionary or FileAccess.get_sha256(glb_path) != manifest.mesh_library_sha256:
		printerr("Geometry manifest does not match GLB")
		return {}
	var bindings := {}
	if not texture_path.is_empty():
		bindings = load_base_bindings(texture_path, manifest)
		if bindings.is_empty():
			return {}
	var meshes := import_meshes(glb_path)
	if meshes.is_empty():
		return {}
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
	var strips_drawn := [0, 0]
	var strip_meshes := [{}, {}]
	var paired: bool = manifest.has("submissions")
	var materials: Array[ShaderMaterial] = []
	var textures := {}
	var submitted_wide := {}
	for record: Dictionary in manifest.instances:
		var strip := int(record.get("strip", 0))
		var id := Vector2i(strip, int(record.draw_ordinal))
		var mesh: Mesh = meshes.get(record.mesh)
		if mesh == null:
			viewport.free()
			return {}
		if not bindings.is_empty() and (not bindings.has(id)
				or not (mesh.surface_get_format(0) & Mesh.ARRAY_FORMAT_TEX_UV)):
			continue
		var scissor: Array = record.scissor_xywh
		var clip := Rect2i(scissor[0], scissor[1], scissor[2], scissor[3])
		var rect: Array = record.projected_xywh
		var bound := Rect2i(rect[0], rect[1], rect[2], rect[3])
		if strip < 0 or strip > int(paired) or clip != STRIP_SCISSORS[strip] \
				or not bound.has_area() or not clip.encloses(bound):
			viewport.free()
			return {}
		bounds.append(bound)
		strips_drawn[strip] += 1
		strip_meshes[strip][record.mesh] = true
		if wide_draws.has(id.y):
			if submitted_wide.has(id.y):
				continue
			submitted_wide[id.y] = true
			clip = Rect2i(Vector2i.ZERO, SIZE)
		var instance := MeshInstance3D.new()
		viewport.add_child(instance)
		instance.mesh = mesh
		instance.extra_cull_margin = 10000.0
		var material := ShaderMaterial.new()
		material.shader = shader
		var columns: Array = record.clip_columns
		material.set_shader_parameter("original_clip", Projection(
			vector4(columns[0]), vector4(columns[1]), vector4(columns[2]), vector4(columns[3])))
		material.set_shader_parameter("original_scissor", Vector4(clip.position.x, clip.position.y, clip.end.x, clip.end.y))
		if bindings.has(id):
			var dds: String = bindings[id]
			if not textures.has(dds):
				var texture := import_base_texture(dds)
				if texture == null:
					viewport.free()
					return {}
				textures[dds] = texture
			material.set_shader_parameter("original_base", textures[dds])
		instance.material_override = material
		materials.append(material)
	if strips_drawn[0] == 0 or (paired and strips_drawn[1] == 0):
		viewport.free()
		return {}
	var shared_meshes := 0
	for name: String in strip_meshes[0]:
		shared_meshes += int(strip_meshes[1].has(name))
	return {"viewport": viewport, "materials": materials, "bounds": bounds,
		"region": Rect2i(Vector2i.ZERO, SIZE) if paired else STRIP_SCISSORS[0],
		"strips_drawn": strips_drawn, "shared_meshes": shared_meshes,
		"texture_count": textures.size(), "source_frame": int(manifest.frame),
		"capture_sha256": manifest.get("capture_sha256", "")}

static func vector4(values: Array) -> Vector4:
	return Vector4(values[0], values[1], values[2], values[3])
