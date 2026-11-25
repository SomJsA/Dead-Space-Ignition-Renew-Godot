extends RefCounted

const CapturedGeometry = preload("res://act13_captured_geometry.gd")
const Feed = preload("res://act13_state_feed.gd")
const DESIGN := Vector2(1280.0, 720.0)
const BACKGROUND := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, depth_draw_never, shadows_disabled;
uniform sampler2D backdrop : repeat_disable, filter_nearest;
uniform sampler2D board : repeat_disable, filter_nearest;
uniform bool layer_board = false;
uniform bool board_premultiplied = false;
uniform vec4 crop_uv;
void vertex() {
	POSITION = vec4(VERTEX.xy, -0.999, 1.0);
}
void fragment() {
	vec2 image_uv = vec2(UV.x, 1.0 - UV.y);
	vec2 coordinate = crop_uv.xy + image_uv * crop_uv.zw;
	vec3 base = texture(backdrop, coordinate).rgb;
	if (layer_board) {
		vec4 surface = texture(board, coordinate);
		base = board_premultiplied ? surface.rgb + base * (1.0 - surface.a) : mix(base, surface.rgb, surface.a);
	}
	ALBEDO = base;
}
"""
const TOOL := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, depth_draw_never, shadows_disabled, blend_%s;
%s
global uniform mat4 act13_camera_delta;
uniform mat4 original_clip;
uniform vec4 crop;
uniform vec2 strip_y;
uniform sampler2D original_base : repeat_enable, filter_linear_mipmap;
uniform vec2 digit_offset = vec2(0.0);
uniform float opacity = 1.0;
varying vec4 projected_clip;
#ifdef TOOL_LIGHTING
uniform vec3 original_normal;
uniform vec3 ambient_and_directional;
uniform vec3 light_positions[2];
uniform vec3 light_scales[2];
uniform vec3 light_colors[2];
varying vec3 original_position;

vec3 tool_light(int index) {
	vec3 direction = (light_positions[index] - original_position) * light_scales[index];
	return clamp(dot(original_normal, normalize(direction)) * light_colors[index], vec3(0.0), vec3(1.0));
}
#endif
void vertex() {
	vec4 reference_clip = original_clip * vec4(VERTEX, 1.0);
	vec4 clip = act13_camera_delta * reference_clip;
	vec2 extent = vec2(1280.0, 720.0);
	vec2 xy = (clip.xy * vec2(1.0, -1.0) * extent +
		clip.ww * (extent - 2.0 * crop.xy - crop.zw)) / crop.zw;
	POSITION = vec4(xy, clip.w - 2.0 * clip.z, clip.w);
	projected_clip = reference_clip;
#ifdef TOOL_LIGHTING
	original_position = VERTEX;
#endif
}
void fragment() {
	float y = (0.5 - 0.5 * projected_clip.y / projected_clip.w) * 720.0;
	if (y < strip_y.x || y >= strip_y.y) discard;
	vec4 pixel = texture(original_base, UV + digit_offset);
#ifdef TOOL_LIGHTING
	pixel.rgb *= ambient_and_directional + tool_light(0) + tool_light(1);
#endif
	ALBEDO = pixel.rgb;
	ALPHA = pixel.a * opacity;
}
"""

var viewport: SubViewport
var region: Rect2i
var counts: Array[int] = []
var _digits: Array[Dictionary] = [{}, {}, {}]
var _tool_hits: Array[Dictionary] = []

func configure(path: String, board_capture: String, backdrop: Texture2D,
		board: Texture2D = null, live_region := Rect2i(), first_draw_priority := 0,
		board_premultiplied := false) -> bool:
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(path.path_join("hud-tools.json")))
	var model := path.path_join("hud-tools.glb")
	if not manifest is Dictionary or (manifest.get("schema") != 1 and manifest.get("schema") != 2) \
			or not manifest.has_all(
			["board_capture_sha256", "model_sha256", "rect", "draws", "textures"]) \
			or manifest.board_capture_sha256 != board_capture \
			or FileAccess.get_sha256(model) != manifest.model_sha256:
		return false
	var with_optics: bool = manifest.schema == 2
	if not manifest.rect is Array or manifest.rect.size() != 4 \
			or not manifest.draws is Array or manifest.draws.size() != (28 if with_optics else 17) \
			or not manifest.textures is Array or manifest.textures.size() != (10 if with_optics else 5):
		return false
	var limits: Array = manifest.rect
	region = Rect2i(limits[0], limits[1], limits[2], limits[3])
	if not region.has_area() or not Rect2i(Vector2i.ZERO, Vector2i(DESIGN)).encloses(region):
		return false
	if live_region.has_area():
		if not live_region.encloses(region):
			return false
		region = live_region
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
	var materials: Array[ShaderMaterial] = []
	for row: Dictionary in manifest.draws:
		if not meshes.has(row.mesh) or not textures.has(row.texture) or row.mode not in ["add", "mix"] \
				or int(row.band) < 0 or int(row.band) > 1:
			return false
		var lit := row.has("lighting")
		var shader_key: String = row.mode + ("_lit" if lit else "")
		if not shaders.has(shader_key):
			var shader := Shader.new()
			shader.code = TOOL % [row.mode, "#define TOOL_LIGHTING" if lit else ""]
			shaders[shader_key] = shader
		var material := ShaderMaterial.new()
		material.shader = shaders[shader_key]
		material.render_priority = first_draw_priority + materials.size()
		var matrix: Array = row.clip
		var clip := Projection(
			CapturedGeometry.vector4(matrix[0]), CapturedGeometry.vector4(matrix[1]),
			CapturedGeometry.vector4(matrix[2]), CapturedGeometry.vector4(matrix[3]))
		material.set_shader_parameter("original_clip", clip)
		# Each of the three captured case meshes has one upper-strip draw.
		if with_optics and int(row.band) == 0 and row.texture == "hud_0146c000.dds":
			_tool_hits.append({"clip": clip, "bounds": meshes[row.mesh].get_aabb()})
		var strip: Rect2i = CapturedGeometry.STRIP_SCISSORS[int(row.band)]
		material.set_shader_parameter("strip_y", Vector2(strip.position.y, strip.end.y))
		material.set_shader_parameter("crop", Vector4(region.position.x, region.position.y, region.size.x, region.size.y))
		material.set_shader_parameter("opacity", row.opacity)
		material.set_shader_parameter("original_base", textures[row.texture])
		if lit:
			_set_lighting(material, row.lighting)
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
	_add_background(backdrop, board, board_premultiplied)
	for index in materials.size():
		_add_mesh(meshes[manifest.draws[index].mesh], materials[index])
	print("HLEIG_ACT13_HUD_TOOLS_READY draws=%d textures=%d" % [materials.size(), textures.size()])
	return true

func tool_at(pixel: Vector2, delta: Projection) -> int:
	if _tool_hits.size() != 3 or counts.size() != 3:
		return -1
	var nearest := INF
	var slot := -1
	for index in _tool_hits.size():
		var entry: Dictionary = _tool_hits[index]
		var clip: Projection = delta * entry.clip
		var box: AABB = entry.bounds
		var lower := Vector2.INF
		var upper := -Vector2.INF
		for corner in range(8):
			var point := box.get_endpoint(corner)
			var ndc := clip * Vector4(point.x, point.y, point.z, 1.0)
			if ndc.w <= 0.01:
				return -1
			var projected := (Vector2.ONE + Vector2(ndc.x, -ndc.y) / ndc.w) * DESIGN * 0.5
			lower = lower.min(projected)
			upper = upper.max(projected)
		var hit := Rect2(lower, upper - lower)
		var distance := pixel.distance_squared_to(hit.get_center())
		if hit.has_point(pixel) and distance < nearest:
			nearest = distance
			slot = index
	return slot

func _set_lighting(material: ShaderMaterial, lighting: Dictionary) -> void:
	material.set_shader_parameter("original_normal", _vector3(lighting.normal))
	material.set_shader_parameter("ambient_and_directional", _vector3(lighting.ambient))
	var positions := PackedVector3Array()
	var scales := PackedVector3Array()
	var colors := PackedVector3Array()
	for point: Dictionary in lighting.points:
		positions.append(_vector3(point.position))
		scales.append(_vector3(point.scale))
		colors.append(_vector3(point.color))
	material.set_shader_parameter("light_positions", positions)
	material.set_shader_parameter("light_scales", scales)
	material.set_shader_parameter("light_colors", colors)

static func _vector3(values: Array) -> Vector3:
	return Vector3(values[0], values[1], values[2])

func _add_background(backdrop: Texture2D, board: Texture2D, board_premultiplied: bool) -> void:
	var shader := Shader.new()
	shader.code = BACKGROUND
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("backdrop", backdrop)
	if board != null:
		material.set_shader_parameter("board", board)
		material.set_shader_parameter("layer_board", true)
		material.set_shader_parameter("board_premultiplied", board_premultiplied)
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
