extends RefCounted

const CapturedGeometry = preload("res://act13_captured_geometry.gd")
const Feed = preload("res://act13_state_feed.gd")
const DESIGN := Vector2(1280.0, 720.0)
const BACKGROUND := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, depth_draw_never, shadows_disabled;

#include "res://act13_render_space.gdshaderinc"

uniform sampler2D backdrop : repeat_disable, filter_nearest;
uniform sampler2D board : repeat_disable, filter_nearest;
uniform bool layer_board = false;
uniform bool board_premultiplied = false;
uniform vec4 crop_uv;
void vertex() {
	POSITION = vec4(VERTEX.xy, act13_backdrop_z(CLIP_SPACE_FAR), 1.0);
}
void fragment() {
	vec2 image_uv = vec2(UV.x, 1.0 - UV.y);
	vec2 coordinate = crop_uv.xy + image_uv * crop_uv.zw;
	vec3 base = texture(backdrop, coordinate).rgb;
	if (layer_board) {
		vec4 surface = texture(board, coordinate);
		base = board_premultiplied ? surface.rgb + base * (1.0 - surface.a) : mix(base, surface.rgb, surface.a);
	}
	ALBEDO = act13_output_color(base, OUTPUT_IS_SRGB);
}
"""
const TOOL := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, depth_draw_never, shadows_disabled, blend_%s;

#include "res://act13_render_space.gdshaderinc"

%s
global uniform mat4 act13_camera_delta;
uniform mat4 original_clip;
uniform bool follow_camera = true;
uniform vec4 crop;
uniform vec2 strip_y;
uniform sampler2D original_base : repeat_enable, filter_linear_mipmap;
uniform vec2 digit_offset = vec2(0.0);
uniform vec2 digit_screen_offset = vec2(0.0);
uniform vec3 digit_tint = vec3(1.0);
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
	vec4 clip = follow_camera ? act13_camera_delta * reference_clip : reference_clip;
	vec2 extent = vec2(1280.0, 720.0);
	vec2 xy = (clip.xy * vec2(1.0, -1.0) * extent +
		clip.ww * (extent - 2.0 * crop.xy - crop.zw +
			2.0 * digit_screen_offset * vec2(1.0, -1.0))) / crop.zw;
	POSITION = vec4(xy, act13_clip_z(clip, CLIP_SPACE_FAR), clip.w);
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
	ALBEDO = act13_output_color(pixel.rgb * digit_tint, OUTPUT_IS_SRGB);
#ifdef TOOL_CONSTANT_ALPHA
	ALPHA = opacity;
#else
	ALPHA = pixel.a * opacity;
#endif
}
"""

# The original case labels descend A, Y, X. The state feed retains A, X, Y.
const TOOL_SLOT_FOR_PANEL := [0, 2, 1]
# The original tool panel shows seat 2 in red above seat 1 in green.
const ROOM_DIGIT_OFFSETS := [Vector2(0.0, -13.0), Vector2(0.0, 33.0)]
const ROOM_DIGIT_TINTS := [Vector3(0.17, 1.0, 0.22), Vector3(1.0, 0.16, 0.19)]
const LEGACY_TOOL_ICON_ATLASES := ["hud_0113e000.dds", "hud_0119e000.dds",
	"hud_011fe000.dds", "hud_0125e000.dds", "hud_012be000.dds", "hud_0131e000.dds"]

var viewport: SubViewport
var region: Rect2i
var counts: Array[int] = []
var _digits: Array[Dictionary] = [{}, {}, {}]
var _tool_hits: Array[Dictionary] = []
var _static_icons: Array[MeshInstance3D] = []
var _icon_variants: Array[MeshInstance3D] = []
var _icon_mask := -1
var _room_hud := false
var _room_counts: Array = []

func configure(path: String, board_capture: String, backdrop: Texture2D,
		board: Texture2D = null, live_region := Rect2i(), first_draw_priority := 0,
		board_premultiplied := false, room_hud := false) -> bool:
	_room_hud = room_hud
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(path.path_join("hud-tools.json")))
	var model := path.path_join("hud-tools.glb")
	if not manifest is Dictionary \
			or (manifest.get("schema") != 1 and manifest.get("schema") != 2 and manifest.get("schema") != 3) \
			or not manifest.has_all(
			["board_capture_sha256", "model_sha256", "rect", "draws", "textures"]) \
			or manifest.board_capture_sha256 != board_capture \
			or FileAccess.get_sha256(model) != manifest.model_sha256:
		return false
	var with_optics: bool = manifest.schema >= 2
	var with_rail: bool = manifest.schema == 3
	var expected := Vector2i(17, 5)
	if with_optics:
		expected = Vector2i(34, 12) if with_rail else Vector2i(28, 10)
	if not manifest.rect is Array or manifest.rect.size() != 4 \
			or not manifest.draws is Array or manifest.draws.size() != expected.x \
			or not manifest.textures is Array or manifest.textures.size() != expected.y:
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
	var rail_draws := 0
	for row: Dictionary in manifest.draws:
		if not meshes.has(row.mesh) or not textures.has(row.texture) or row.mode not in ["add", "mix"] \
				or int(row.band) < 0 or int(row.band) > 1:
			return false
		var lit := row.has("lighting")
		var rail: bool = row.get("constant_alpha", false) == true
		if rail and (not with_rail or lit or row.has("slot") or row.mode != "add"
				or not is_finite(row.opacity) or row.opacity <= 0 or row.opacity > 1):
			return false
		rail_draws += int(rail)
		var defines := "#define TOOL_LIGHTING" if lit else ""
		if rail:
			defines = "#define TOOL_CONSTANT_ALPHA"
		var shader_key: String = row.mode + defines
		if not shaders.has(shader_key):
			var shader := Shader.new()
			shader.code = TOOL % [row.mode, defines]
			shaders[shader_key] = shader
		var material := ShaderMaterial.new()
		material.shader = shaders[shader_key]
		material.render_priority = first_draw_priority + materials.size()
		var matrix: Array = row.clip
		var clip := Projection(
			CapturedGeometry.vector4(matrix[0]), CapturedGeometry.vector4(matrix[1]),
			CapturedGeometry.vector4(matrix[2]), CapturedGeometry.vector4(matrix[3]))
		material.set_shader_parameter("original_clip", clip)
		material.set_shader_parameter("follow_camera", not room_hud)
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
	if with_rail and rail_draws != 6:
		return false
	for digit in _digits:
		if digit.is_empty():
			return false
	viewport = SubViewport.new()
	viewport.size = region.size
	viewport.own_world_3d = true
	viewport.transparent_bg = room_hud
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var camera := Camera3D.new()
	viewport.add_child(camera)
	camera.current = true
	if not room_hud:
		_add_background(backdrop, board, board_premultiplied)
	for index in materials.size():
		var row: Dictionary = manifest.draws[index]
		var mesh: Mesh = meshes[row.mesh]
		var material := materials[index]
		var node := _add_mesh(mesh, material)
		if row.texture in LEGACY_TOOL_ICON_ATLASES:
			_static_icons.append(node)
		if row.has("slot"):
			var leading := material.duplicate() as ShaderMaterial
			var glyph := _add_mesh(mesh, leading)
			glyph.hide()
			var digit: Dictionary = _digits[int(row.slot)]
			digit["leading"] = glyph
			digit["spacing"] = _digit_spacing(mesh, material.get_shader_parameter("original_clip"))
			if room_hud:
				var second := _add_mesh(mesh, material.duplicate() as ShaderMaterial)
				var second_prefix := _add_mesh(mesh, material.duplicate() as ShaderMaterial)
				second_prefix.hide()
				digit["other"] = {"material": second.material_override, "leading": second_prefix,
					"spacing": digit.spacing, "offsets": digit.offsets}
	if FileAccess.file_exists(path.path_join("hud-tool-icons.json")):
		_bind_icon_variants(path, first_draw_priority)
	print("HLEIG_ACT13_HUD_TOOLS_READY draws=%d textures=%d" % [materials.size(), textures.size()])
	return true

func _bind_icon_variants(folder: String, priority: int) -> void:
	var file := folder.path_join("hud-tool-icons.glb")
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("hud-tool-icons.json")))
	if not data is Dictionary or data.get("schema") != 1 or not data.get("variants") is Array \
			or data.variants.size() != 6 or FileAccess.get_sha256(file) != data.get("model_sha256"):
		return
	var meshes := CapturedGeometry.import_meshes(file)
	var textures: Array[Texture2D] = []
	for row: Dictionary in data.variants:
		if not row.has_all(["mesh", "file", "sha256", "strips"]) or not meshes.has(row.mesh) \
				or row.file.get_file() != row.file or row.strips.size() != 2:
			return
		var path := folder.path_join(row.file)
		if FileAccess.get_sha256(path) != row.sha256:
			return
		var atlas := CapturedGeometry.import_base_texture(path, 9)
		if atlas == null:
			return
		textures.append(atlas)
	var shader := Shader.new()
	shader.code = TOOL % ["mix", "#define TOOL_LIGHTING"]
	for index in data.variants.size():
		var row: Dictionary = data.variants[index]
		for band in 2:
			var settings: Dictionary = row.strips[band]
			var material := ShaderMaterial.new()
			material.shader = shader
			material.render_priority = priority + 24 + band
			var pose: Array = settings.clip
			material.set_shader_parameter("original_clip", Projection(
				CapturedGeometry.vector4(pose[0]), CapturedGeometry.vector4(pose[1]),
				CapturedGeometry.vector4(pose[2]), CapturedGeometry.vector4(pose[3])))
			material.set_shader_parameter("follow_camera", not _room_hud)
			var strip: Rect2i = CapturedGeometry.STRIP_SCISSORS[band]
			material.set_shader_parameter("strip_y", Vector2(strip.position.y, strip.end.y))
			material.set_shader_parameter("crop", Vector4(region.position.x, region.position.y, region.size.x, region.size.y))
			material.set_shader_parameter("original_base", textures[index])
			material.set_shader_parameter("opacity", settings.opacity)
			_set_lighting(material, settings.lighting)
			var node := _add_mesh(meshes[row.mesh], material)
			node.hide()
			_icon_variants.append(node)

func _update_icon_variants(event: Dictionary) -> bool:
	if _icon_variants.is_empty():
		return false
	var mask: int = event.get("draw_swap", {}).get("tool_icons", -1)
	if mask == _icon_mask:
		return false
	_icon_mask = mask
	for node in _static_icons:
		node.visible = mask < 0
	for slot in 3:
		var lit := (mask & (1 << slot)) != 0
		for band in 2:
			_icon_variants[4 * slot + band].visible = mask >= 0 and lit
			_icon_variants[4 * slot + 2 + band].visible = mask >= 0 and not lit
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

func _add_mesh(mesh: Mesh, material: ShaderMaterial) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = material
	node.extra_cull_margin = 10000.0
	viewport.add_child(node)
	return node

func _digit_spacing(mesh: Mesh, clip: Projection) -> float:
	var bounds := mesh.get_aabb()
	var left := INF
	var right := -INF
	for index in range(8):
		var point := bounds.get_endpoint(index)
		var projected := clip * Vector4(point.x, point.y, point.z, 1.0)
		if projected.w <= 0.0:
			return 5.0
		var x := projected.x / projected.w
		left = minf(left, x)
		right = maxf(right, x)
	return 0.16 * (right - left) * DESIGN.x

func update(event: Dictionary) -> bool:
	var icons_changed := _update_icon_variants(event)
	var next: Array[int] = []
	if event.phase == Feed.FRAME and event.get("player", -1) == 0 and event.tools.size() >= 3:
		for slot in _digits.size():
			var value: int = event.tools[TOOL_SLOT_FOR_PANEL[slot]].x
			if value < 0 or value > 99:
				next.clear()
				break
			next.append(value)
	if next == counts:
		if icons_changed:
			viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
		return icons_changed
	counts = next
	if not counts.is_empty():
		for slot in _digits.size():
			_show_digits(_digits[slot], counts[slot])
		viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	return true

func update_room(seats: Array, active_seat: int) -> bool:
	if not _room_hud or seats.size() != 2 or active_seat not in [1, 2]:
		return false
	for row: Variant in seats:
		if not row is Array or row.size() != 3:
			return false
		for value: Variant in row:
			if not value is int or value < 0 or value > 99:
				return false
	var mask := 0
	for slot in _digits.size():
		if seats[active_seat - 1][TOOL_SLOT_FOR_PANEL[slot]] > 0:
			mask |= 1 << slot
	var icons_changed := _update_icon_variants({"draw_swap": {"tool_icons": mask}})
	if seats == _room_counts and not icons_changed:
		return true
	_room_counts = seats.duplicate(true)
	for slot in _digits.size():
		_show_digits(_digits[slot], seats[0][TOOL_SLOT_FOR_PANEL[slot]],
			ROOM_DIGIT_OFFSETS[0], ROOM_DIGIT_TINTS[0])
		_show_digits(_digits[slot].other, seats[1][TOOL_SLOT_FOR_PANEL[slot]],
			ROOM_DIGIT_OFFSETS[1], ROOM_DIGIT_TINTS[1])
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	return true

static func _show_digits(digit: Dictionary, value: int,
		screen_offset := Vector2.ZERO, tint := Vector3.ONE) -> void:
	var leading: MeshInstance3D = digit.leading
	var material: ShaderMaterial = digit.material
	var offset: Array = digit.offsets[value % 10]
	var spacing := Vector2(digit.spacing, 0.0) if value >= 10 else Vector2.ZERO
	material.set_shader_parameter("digit_offset", Vector2(offset[0], offset[1]))
	material.set_shader_parameter("digit_screen_offset", screen_offset + spacing)
	material.set_shader_parameter("digit_tint", tint)
	leading.visible = value >= 10
	if leading.visible:
		@warning_ignore("integer_division")
		var tens: Array = digit.offsets[value / 10]
		var prefix := leading.material_override as ShaderMaterial
		prefix.set_shader_parameter("digit_offset", Vector2(tens[0], tens[1]))
		prefix.set_shader_parameter("digit_screen_offset", screen_offset - spacing)
		prefix.set_shader_parameter("digit_tint", tint)
