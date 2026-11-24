extends RefCounted

const CapturedGeometry = preload("res://act13_captured_geometry.gd")
const Feed = preload("res://act13_state_feed.gd")
const DESIGN := Vector2(1280.0, 720.0)
const BACKGROUND := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, depth_draw_never, shadows_disabled;
uniform sampler2D backdrop : repeat_disable, filter_nearest;
uniform vec4 crop_uv;
void vertex() {
	POSITION = vec4(VERTEX.xy, -0.999, 1.0);
}
void fragment() {
	vec2 image_uv = vec2(UV.x, 1.0 - UV.y);
	ALBEDO = texture(backdrop, crop_uv.xy + image_uv * crop_uv.zw).rgb;
}
"""
const TOOL := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, depth_draw_never, shadows_disabled, blend_%s;
uniform mat4 original_clip;
uniform vec4 crop;
uniform vec2 strip_y;
uniform sampler2D original_base : repeat_enable, filter_linear_mipmap;
uniform vec2 digit_offset = vec2(0.0);
uniform float opacity = 1.0;
varying vec4 projected_clip;
void vertex() {
	vec4 clip = original_clip * vec4(VERTEX, 1.0);
	vec2 extent = vec2(1280.0, 720.0);
	vec2 xy = (clip.xy * vec2(1.0, -1.0) * extent +
		clip.ww * (extent - 2.0 * crop.xy - crop.zw)) / crop.zw;
	POSITION = vec4(xy, clip.w - 2.0 * clip.z, clip.w);
	projected_clip = clip;
}
void fragment() {
	float y = (0.5 - 0.5 * projected_clip.y / projected_clip.w) * 720.0;
	if (y < strip_y.x || y >= strip_y.y) discard;
	vec4 pixel = texture(original_base, UV + digit_offset);
	ALBEDO = pixel.rgb;
	ALPHA = pixel.a * opacity;
}
"""

var viewport: SubViewport
var region: Rect2i
var counts: Array[int] = []
var _digits: Array[Dictionary] = [{}, {}, {}]

func configure(path: String, board_capture: String, backdrop: Texture2D) -> bool:
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(path.path_join("hud-tools.json")))
	var model := path.path_join("hud-tools.glb")
	if not manifest is Dictionary or manifest.get("schema") != 1 or not manifest.has_all(
			["board_capture_sha256", "model_sha256", "rect", "draws", "textures"]) \
			or manifest.board_capture_sha256 != board_capture \
			or FileAccess.get_sha256(model) != manifest.model_sha256:
		return false
	if not manifest.rect is Array or manifest.rect.size() != 4 \
			or not manifest.draws is Array or manifest.draws.size() != 17 \
			or not manifest.textures is Array or manifest.textures.size() != 5:
		return false
	var limits: Array = manifest.rect
	region = Rect2i(limits[0], limits[1], limits[2], limits[3])
	if not region.has_area() or not Rect2i(Vector2i.ZERO, Vector2i(DESIGN)).encloses(region):
		return false
	var textures := {}
	for row: Dictionary in manifest.textures:
		var leaf: String = row.file
		if leaf.get_file() != leaf or FileAccess.get_sha256(path.path_join(leaf)) != row.sha256:
			return false
		var texture := CapturedGeometry.import_base_texture(path.path_join(leaf), int(row.mips))
		if texture == null:
			return false
		textures[leaf] = texture
	var meshes := CapturedGeometry.import_meshes(model)
	var shaders := {}
	for mode: String in ["add", "mix"]:
		var shader := Shader.new()
		shader.code = TOOL % mode
		shaders[mode] = shader
	var materials: Array[ShaderMaterial] = []
	for row: Dictionary in manifest.draws:
		if not meshes.has(row.mesh) or not textures.has(row.texture) or not shaders.has(row.mode) \
				or int(row.band) < 0 or int(row.band) > 1:
			return false
		var material := ShaderMaterial.new()
		material.shader = shaders[row.mode]
		material.render_priority = materials.size()
		var matrix: Array = row.clip
		material.set_shader_parameter("original_clip", Projection(
			CapturedGeometry.vector4(matrix[0]), CapturedGeometry.vector4(matrix[1]),
			CapturedGeometry.vector4(matrix[2]), CapturedGeometry.vector4(matrix[3])))
		var strip: Rect2i = CapturedGeometry.STRIP_SCISSORS[int(row.band)]
		material.set_shader_parameter("strip_y", Vector2(strip.position.y, strip.end.y))
		material.set_shader_parameter("crop", Vector4(region.position.x, region.position.y, region.size.x, region.size.y))
		material.set_shader_parameter("opacity", row.opacity)
		material.set_shader_parameter("original_base", textures[row.texture])
		materials.append(material)
		if row.has("slot"):
			var slot := int(row.slot)
			if slot < 0 or slot >= _digits.size() or not _digits[slot].is_empty() or row.offsets.size() != 10:
				return false
			_digits[slot] = {"material": material, "offsets": row.offsets}
	for digit in _digits:
		if digit.is_empty():
			return false
	viewport = SubViewport.new()
	viewport.size = region.size
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var camera := Camera3D.new()
	viewport.add_child(camera)
	camera.current = true
	_add_background(backdrop)
	for index in materials.size():
		_add_mesh(meshes[manifest.draws[index].mesh], materials[index])
	return true

func _add_background(backdrop: Texture2D) -> void:
	var shader := Shader.new()
	shader.code = BACKGROUND
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("backdrop", backdrop)
	var origin := Vector2(region.position) / DESIGN
	var dimensions := Vector2(region.size) / DESIGN
	material.set_shader_parameter("crop_uv", Vector4(origin.x, origin.y, dimensions.x, dimensions.y))
	var quad := QuadMesh.new()
	quad.size = Vector2(2.0, 2.0)
	_add_mesh(quad, material)

func _add_mesh(mesh: Mesh, material: ShaderMaterial) -> void:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = material
	node.extra_cull_margin = 10000.0
	viewport.add_child(node)

func update(event: Dictionary) -> bool:
	var next: Array[int] = []
	if event.phase == Feed.FRAME and event.get("player", -1) == 0 and event.tools.size() >= 3:
		for slot in _digits.size():
			var value: int = event.tools[slot].x
			if value < 0 or value >= _digits[slot].offsets.size():
				next.clear()
				break
			next.append(value)
	if next == counts:
		return false
	counts = next
	if not counts.is_empty():
		for slot in _digits.size():
			var offset: Array = _digits[slot].offsets[counts[slot]]
			_digits[slot].material.set_shader_parameter("digit_offset", Vector2(offset[0], offset[1]))
		viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	return true
