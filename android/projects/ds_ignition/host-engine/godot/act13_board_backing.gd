extends RefCounted

const Geometry = preload("res://act13_captured_geometry.gd")
const DRAW := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;

#include "res://act13_render_space.gdshaderinc"

global uniform mat4 act13_camera_delta;
uniform mat4 original_clip;
uniform mat4 original_world;
uniform sampler2D base_color : repeat_enable, filter_linear_mipmap;
uniform sampler2D specular_map : repeat_enable, filter_linear_mipmap;
uniform bool textured = false;
uniform vec3 tint = vec3(1.0);
uniform float base_gain;
uniform vec3 directional[3];
uniform vec3 directional_colors[3];
varying vec3 world_position;
varying vec3 original_color;

void vertex() {
	vec4 point = vec4(VERTEX, 1.0);
	vec4 clip = act13_camera_delta * (original_clip * point);
	POSITION = vec4(clip.x, -clip.y, act13_clip_z(clip, CLIP_SPACE_FAR), clip.w);
	world_position = (original_world * point).xyz;
	original_color = COLOR.rgb;
}

void fragment() {
	vec3 surface_normal = normalize(cross(dFdx(world_position), dFdy(world_position)));
	surface_normal *= surface_normal.z < 0.0 ? -1.0 : 1.0;
	vec3 illumination = vec3(base_gain);
	for (int i = 0; i < 3; ++i) {
		illumination += clamp(directional_colors[i] * dot(surface_normal, directional[i]), 0.0, 1.0);
	}
	// The original uses a runtime cubemap for these highlights. Keep its
	// authored spatial pattern while the live reflection source is recovered.
	vec3 surface = tint;
	vec3 highlights = vec3(0.0);
	if (textured) {
		surface *= texture(base_color, UV).rgb * original_color;
		highlights = texture(specular_map, UV).rgb * 0.16;
	}
	ALBEDO = act13_output_color(surface * illumination + highlights, OUTPUT_IS_SRGB);
}
"""
const PANEL := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;

#include "res://act13_render_space.gdshaderinc"

global uniform mat4 act13_camera_delta;
uniform mat4 original_clip;
uniform mat4 original_world;
uniform sampler2D panel_mask : repeat_enable, filter_linear_mipmap;
uniform vec3 tint;
uniform vec3 lit_tint;
uniform vec3 emissive_dark;
uniform vec3 emissive_bright;
uniform float base_gain;
uniform float light_scale;
uniform vec3 ambient;
uniform vec3 directional[3];
uniform vec3 directional_colors[3];
uniform vec3 point_positions[2];
uniform vec3 point_scales[2];
uniform vec3 point_colors[2];
varying vec3 source_normal;
varying vec3 world_position;

void vertex() {
	vec4 point = vec4(VERTEX, 1.0);
	vec4 clip = act13_camera_delta * (original_clip * point);
	POSITION = vec4(clip.x, -clip.y, act13_clip_z(clip, CLIP_SPACE_FAR), clip.w);
	world_position = (original_world * point).xyz;
	source_normal = normalize(mat3(original_world) * NORMAL);
}

void fragment() {
	float mask = texture(panel_mask, UV).a;
	vec3 normal = normalize(source_normal);
	vec3 illumination = ambient;
	for (int i = 0; i < 3; ++i) {
		illumination += clamp(directional_colors[i] * dot(normal, directional[i]), 0.0, 1.0);
	}
	for (int i = 0; i < 2; ++i) {
		vec3 light = normalize((point_positions[i] - world_position) * point_scales[i]);
		illumination += clamp(point_colors[i] * dot(normal, light), 0.0, 1.0);
	}
	vec3 color = mix(emissive_dark, emissive_bright, mask) * base_gain
		+ mix(tint, lit_tint, mask) * illumination * light_scale;
	ALBEDO = act13_output_color(color, OUTPUT_IS_SRGB);
}
"""
const PCB := """
shader_type spatial;
render_mode unshaded, fog_disabled%s;

#include "res://act13_render_space.gdshaderinc"

%s
global uniform mat4 act13_camera_delta;
uniform mat4 original_clip;
uniform mat4 original_world;
uniform mat3 original_normal_basis;
uniform bool has_normal_basis = false;
uniform bool cell_color = false;
uniform sampler2D base_color : repeat_enable, filter_linear_mipmap;
uniform sampler2D specular_map : repeat_enable, filter_linear_mipmap;
uniform sampler2D normal_map : repeat_enable, filter_linear_mipmap;
uniform samplerCube reflection_map : filter_linear;
uniform bool source_reflection = false;
#ifdef CABINET_COVER
uniform samplerCube fill_environment : filter_linear;
uniform float opacity;
uniform float fill_strength;
uniform float facing_power;
uniform vec3 coat_tint;
uniform bool separate_cover_lighting = false;
uniform vec4 facing_diffuse;
uniform vec3 point_specular_tint;
#endif
#ifdef WIDE_CABINET_COVER
uniform vec4 normal_influence;
uniform float base_color_strength;
uniform vec2 grazing_curve;
#endif
uniform float base_gain;
uniform float specular_exponent;
uniform vec3 eye;
uniform vec3 ambient;
uniform vec3 directional[3];
uniform vec3 directional_colors[3];
uniform vec3 point_positions[2];
uniform vec3 point_scales[2];
uniform vec3 point_colors[2];
varying vec3 world_position;
varying vec3 source_normal;
varying vec3 source_tangent;
varying vec3 source_bitangent;
varying vec3 vertex_tint;

void vertex() {
	vec4 point = vec4(VERTEX, 1.0);
	vec4 clip = act13_camera_delta * (original_clip * point);
	POSITION = vec4(clip.x, -clip.y, act13_clip_z(clip, CLIP_SPACE_FAR), clip.w);
	world_position = (original_world * point).xyz;
	mat3 basis = has_normal_basis ? original_normal_basis : mat3(original_world);
	source_normal = normalize(basis * NORMAL);
	source_tangent = normalize(basis * TANGENT);
	// The original vertex shader uses tangent cross normal for this axis.
	source_bitangent = normalize(basis * -BINORMAL);
	vertex_tint = COLOR.rgb;
}

void fragment() {
	vec4 encoded = texture(normal_map, UV);
#ifdef WIDE_CABINET_COVER
	vec2 slopes = mix(vec2(encoded.r * encoded.a, encoded.g) * normal_influence.x,
		normal_influence.yz, normal_influence.w);
	vec2 xy = vec2(2.0 * slopes.y - 1.0, 1.0 - 2.0 * slopes.x);
#else
	vec2 xy = vec2(2.0 * encoded.g - 1.0, 1.0 - 2.0 * encoded.r * encoded.a);
#endif
	float z = sqrt(abs(1.0 - dot(xy, xy)));
	vec3 normal = normalize(source_bitangent * xy.x + source_tangent * xy.y + source_normal * z);
	vec3 reflected = reflect(normalize(world_position - eye), normal);
	vec3 illumination = cell_color ? vertex_tint : ambient + vec3(base_gain);
#ifdef WIDE_CABINET_COVER
	vec3 specular = point_specular_tint;
#else
	vec3 specular = texture(specular_map, UV).rgb;
#endif
#ifdef CABINET_COVER
	vec3 environment = source_reflection ? texture(reflection_map, reflected).rgb : vec3(0.0);
	vec3 highlights = vec3(0.0);
#else
	vec3 environment = source_reflection ? texture(reflection_map, reflected).rgb : vec3(0.16);
	vec3 highlights = specular * environment;
#endif
	for (int i = 0; i < 3; ++i) {
		illumination += clamp(directional_colors[i] * dot(normal, directional[i]), 0.0, 1.0);
	}
	for (int i = 0; i < 2; ++i) {
		vec3 light = normalize((point_positions[i] - world_position) * point_scales[i]);
		illumination += clamp(point_colors[i] * dot(normal, light), 0.0, 1.0);
		vec3 tint = specular;
#ifdef CABINET_COVER
		if (separate_cover_lighting) {
			tint = point_specular_tint;
		}
#endif
		highlights += tint * point_colors[i] * pow(clamp(dot(reflected, light), 0.0, 1.0), specular_exponent);
	}
	vec4 diffuse = texture(base_color, UV);
#ifdef CABINET_COVER
	vec3 fill = texture(fill_environment, reflected).rgb;
#ifdef WIDE_CABINET_COVER
	vec3 material_color = diffuse.rgb * base_color_strength + fill * fill_strength;
#else
	vec3 material_color = mix(specular + fill * fill_strength, diffuse.rgb, diffuse.a);
#endif
	float facing = 1.0 - clamp(dot(normal, normalize(eye - world_position)), 0.0, 1.0);
	if (separate_cover_lighting) {
		material_color += clamp(facing_diffuse.rgb * pow(facing, facing_diffuse.a), 0.0, 1.0);
	}
	float grazing = pow(facing, facing_power);
#ifdef WIDE_CABINET_COVER
	grazing = clamp(grazing * grazing_curve.x + grazing_curve.y, 0.0, 1.0);
	environment *= point_specular_tint;
#endif
	vec3 color = mix(material_color * illumination, coat_tint, grazing) + environment + highlights;
	ALBEDO = act13_output_color(color, OUTPUT_IS_SRGB);
	ALPHA = opacity;
#else
	ALBEDO = act13_output_color(diffuse.rgb * illumination + highlights, OUTPUT_IS_SRGB);
	%s
#endif
}
"""

static func attach(root: String, board: Dictionary) -> bool:
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(root.path_join("board-backing.json")))
	var model := root.path_join("board-backing.glb")
	if not manifest is Dictionary:
		return false
	var schema := int(manifest.get("schema", 0))
	if schema not in [1, 2, 3] or manifest.get("board_capture_sha256") != board.capture_sha256 \
			or FileAccess.get_sha256(model) != manifest.get("model_sha256") \
			or not manifest.get("draws") is Array:
		return false
	var draw_count: int = manifest.draws.size()
	if (schema == 3 and (draw_count <= 7 or draw_count > 135)) \
			or (schema < 3 and draw_count != (4 if schema == 1 else 7)):
		return false
	var meshes := Geometry.import_meshes(model)
	var textures := {}
	var shader := Shader.new()
	shader.code = DRAW
	var panel_shader := Shader.new()
	panel_shader.code = PANEL
	var pcb_shader := Shader.new()
	pcb_shader.code = PCB % [", cull_disabled", "", ""]
	var translucent_pcb := Shader.new()
	var premultiplied := false
	var reflection := Geometry.load_reflection(root, "board-pcb-reflection", board.capture_sha256) if schema >= 2 else null
	var cell_reflection: Cubemap
	if schema == 3:
		var fetch = manifest.get("cell_reflection_fetch")
		if not fetch is Array or fetch.size() != 6:
			return false
		cell_reflection = Geometry.load_reflection(root, "board-cell-reflection", board.capture_sha256, fetch)
		if cell_reflection == null:
			return false
	var materials: Array[ShaderMaterial] = []
	for row: Dictionary in manifest.draws:
		if not meshes.has(row.mesh):
			return false
		var material := ShaderMaterial.new()
		var panel: Dictionary = row.get("panel", {})
		var pcb: Dictionary = row.get("pcb", {})
		material.shader = shader
		var samplers := ["base_color", "specular_map"]
		var expected_counts := [0, 2]
		if not panel.is_empty():
			material.shader = panel_shader
			samplers = ["panel_mask"]
			expected_counts = [1]
		if not pcb.is_empty():
			material.shader = pcb_shader
			samplers.append("normal_map")
			expected_counts = [3]
			if row.get("source_alpha", false) == true:
				if not premultiplied:
					translucent_pcb.code = PCB % [", cull_disabled, depth_draw_never, blend_mix", "", "ALPHA = diffuse.a;"]
					premultiplied = true
				material.shader = translucent_pcb
				material.render_priority = Material.RENDER_PRIORITY_MIN
		if not row.textures is Array or row.textures.size() not in expected_counts:
			return false
		for index in row.textures.size():
			var binding: Dictionary = row.textures[index]
			var file: String = binding.file
			if not textures.has(file):
				var path := root.path_join(file)
				if file != file.get_file() or FileAccess.get_sha256(path) != binding.sha256:
					return false
				var mip_hashes = binding.get("mip_sha256", [])
				if not mip_hashes is Array:
					return false
				var texture := Geometry.import_base_texture(path, mip_hashes.size() - 1)
				if texture == null:
					return false
				textures[file] = texture
			material.set_shader_parameter(samplers[index], textures[file])
		material.set_shader_parameter("original_clip", _projection(row.clip))
		material.set_shader_parameter("original_world", _projection(row.world))
		material.set_shader_parameter("base_gain", row.base_gain)
		for parameter in ["directional", "directional_colors"]:
			material.set_shader_parameter(parameter, _vectors(row[parameter]))
		if panel.is_empty() and pcb.is_empty():
			material.set_shader_parameter("tint", _vec3(row.tint))
			material.set_shader_parameter("textured", not row.textures.is_empty())
		if not panel.is_empty():
			material.set_shader_parameter("tint", _vec3(row.tint))
			material.set_shader_parameter("light_scale", panel.light_scale)
			for parameter in ["lit_tint", "emissive_dark", "emissive_bright"]:
				material.set_shader_parameter(parameter, _vec3(panel[parameter]))
			_set_point_lights(material, panel)
		if not pcb.is_empty():
			var is_cell: bool = row.get("cell", false) == true
			if is_cell and cell_reflection == null:
				return false
			material.set_shader_parameter("cell_color", is_cell)
			if row.has("normal_basis"):
				var basis: Array = row.normal_basis
				material.set_shader_parameter("original_normal_basis",
					Basis(_vec3(basis[0]), _vec3(basis[1]), _vec3(basis[2])))
				material.set_shader_parameter("has_normal_basis", true)
			material.set_shader_parameter("eye", _vec3(pcb.eye))
			material.set_shader_parameter("specular_exponent", pcb.specular_exponent)
			_set_point_lights(material, pcb)
			var cube := cell_reflection if is_cell else reflection
			if cube != null:
				material.set_shader_parameter("reflection_map", cube)
				material.set_shader_parameter("source_reflection", true)
		materials.append(material)
	for index in materials.size():
		var instance := MeshInstance3D.new()
		instance.mesh = meshes[manifest.draws[index].mesh]
		instance.material_override = materials[index]
		instance.extra_cull_margin = 10000.0
		board.viewport.add_child(instance)
		if materials[index].shader == translucent_pcb:
			board["light_pcb"] = _pcb_light_surface(instance.mesh, materials[index])
		var normal_binding: Variant = manifest.draws[index].get("rail_light_normal_map")
		if normal_binding != null:
			var surface := _rail_light_surface(root, instance.mesh, materials[index], normal_binding)
			if not surface.is_empty():
				board["rail_light_surface"] = surface
	print("HLEIG_ACT13_BOARD_BACKING_READY draws=%d textures=%d" % [materials.size(), textures.size()])
	if reflection != null:
		print("HLEIG_ACT13_PCB_REFLECTION_READY")
	board["premultiplied"] = premultiplied
	if FileAccess.file_exists(root.path_join("board-cover.json")) and not _attach_cover(root, board, premultiplied):
		push_warning("Invalid Act 13 cabinet cover binding")
	return true

static func _rail_light_surface(root: String, mesh: Mesh, material: ShaderMaterial, binding: Variant) -> Dictionary:
	if not binding is Dictionary or not binding.get("file") is String or not binding.get("sha256") is String:
		return {}
	var file: String = binding.file
	var path := root.path_join(file)
	var attributes := Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_TANGENT | Mesh.ARRAY_FORMAT_TEX_UV
	if (file.get_file() != file or FileAccess.get_sha256(path) != binding.sha256
			or mesh.get_surface_count() != 1 or (mesh.surface_get_format(0) & attributes) != attributes):
		return {}
	var texture := Geometry.import_base_texture(path, 0)
	if texture == null:
		return {}
	var world: Projection = material.get_shader_parameter("original_world")
	return {"mesh": mesh, "world": world, "normal_map": texture,
		"normal": Basis(Vector3(world.x.x, world.x.y, world.x.z),
			Vector3(world.y.x, world.y.y, world.y.z), Vector3(world.z.x, world.z.y, world.z.z))}

static func _pcb_light_surface(mesh: Mesh, material: ShaderMaterial) -> Dictionary:
	if mesh.get_surface_count() != 1 or mesh.surface_get_primitive_type(0) != Mesh.PRIMITIVE_TRIANGLES \
			or material.get_shader_parameter("original_world") != Projection.IDENTITY:
		return {}
	var bounds := mesh.get_aabb()
	if bounds.size.z > 0.001 or minf(bounds.size.x, bounds.size.y) <= 0.0:
		return {}
	var arrays := mesh.surface_get_arrays(0)
	if not arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array or not arrays[Mesh.ARRAY_TEX_UV] is PackedVector2Array \
			or not arrays[Mesh.ARRAY_NORMAL] is PackedVector3Array or not arrays[Mesh.ARRAY_TANGENT] is PackedFloat32Array \
			or not arrays[Mesh.ARRAY_INDEX] is PackedInt32Array:
		return {}
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	if vertices.is_empty() or uvs.size() != vertices.size() or normals.is_empty() \
			or tangents.size() < 4 or indices.size() % 3 != 0:
		return {}
	var area := bounds.size.x * bounds.size.y
	var triangle_area := 0.0
	for offset in range(0, indices.size(), 3):
		var a := vertices[indices[offset]]
		var b := vertices[indices[offset + 1]]
		var c := vertices[indices[offset + 2]]
		triangle_area += absf((b - a).cross(c - a).z) * 0.5
	if absf(triangle_area - area) > area * 0.001:
		return {}
	var minimum := Vector2(bounds.position.x, bounds.position.y)
	var maximum := minimum + Vector2(bounds.size.x, bounds.size.y)
	var first := Vector2.INF
	var last := Vector2.INF
	for index in vertices.size():
		var point := vertices[index]
		var uv := uvs[index]
		if is_equal_approx(point.x, minimum.x):
			first.x = uv.x
		if is_equal_approx(point.y, minimum.y):
			first.y = uv.y
		if is_equal_approx(point.x, maximum.x):
			last.x = uv.x
		if is_equal_approx(point.y, maximum.y):
			last.y = uv.y
	if not first.is_finite() or not last.is_finite():
		return {}
	var uv_scale := (last - first) / (maximum - minimum)
	var uv_origin := first - minimum * uv_scale
	for index in vertices.size():
		var point := vertices[index]
		if (Vector2(point.x, point.y) * uv_scale + uv_origin).distance_to(uvs[index]) > 0.001:
			return {}
	var normal := normals[0]
	var tangent := Vector3(tangents[0], tangents[1], tangents[2])
	var bitangent := -normal.cross(tangent) * tangents[3]
	if material.get_shader_parameter("has_normal_basis") == true:
		var basis: Basis = material.get_shader_parameter("original_normal_basis")
		normal = (basis * normal).normalized()
		tangent = (basis * tangent).normalized()
		bitangent = (basis * bitangent).normalized()
	var normal_map: Texture2D = material.get_shader_parameter("normal_map")
	if normal_map == null:
		return {}
	return {"bounds": Vector4(minimum.x, minimum.y, maximum.x, maximum.y),
		"height": bounds.get_center().z, "uv_scale": uv_scale, "uv_origin": uv_origin,
		"normal_basis": Basis(bitangent, tangent, normal), "normal_map": normal_map}

static func attach_campaign_cover(root: String, target: Dictionary, reflection: Cubemap, witness: Dictionary,
		wide: bool) -> bool:
	var source := {"viewport": target.viewport, "capture_sha256": witness.get("board_capture_sha256", ""),
		"component_reflection": reflection, "component_reflection_fetch": witness.get("reflection_fetch", [])}
	if not _attach_cover(root, source, target.get("premultiplied", false), wide):
		return false
	target["cover_pose"] = source.cover_pose
	return true

static func _attach_cover(root: String, board: Dictionary, premultiplied: bool, wide := false) -> bool:
	if not premultiplied:
		return false
	var basename := "board-cover-wide" if wide else "board-cover"
	var model := root.path_join(basename + ".glb")
	var manifest_path := root.path_join(basename + ".json")
	# Campaign board bundles may intentionally omit the optional cabinet-cover
	# export. Do not parse a missing manifest as a startup error.
	if not FileAccess.file_exists(manifest_path) or not FileAccess.file_exists(model):
		return false
	var row = JSON.parse_string(FileAccess.get_file_as_string(manifest_path))
	if not row is Dictionary or not int(row.get("schema", 0)) in ([3] if wide else [1, 2]) \
			or row.get("board_capture_sha256") != board.capture_sha256 \
			or FileAccess.get_sha256(model) != row.get("model_sha256") \
			or not row.get("detail_fetch") is Array or row.detail_fetch.size() != 6 \
			or not row.has_all(["clip", "world", "normal_basis", "opacity", "fill_strength", "facing_power",
				"specular_exponent", "eye", "coat_tint", "directional", "directional_colors", "ambient",
				"point_positions", "point_scales", "point_colors"]) \
			or not row.get("textures") is Array or row.textures.size() != (2 if wide else 3) \
			or not row.get("reflection_fetch") is Array or row.reflection_fetch.size() != 6:
		return false
	var source_lighting := int(row.schema) >= 2
	var windows_slot15: Variant = row.get("windows_d3d12_slot15_zero_sha256")
	if windows_slot15 != null and (not windows_slot15 is String or windows_slot15.length() != 64):
		return false
	if source_lighting and (not row.get("facing_diffuse") is Array or row.facing_diffuse.size() != 4 \
			or not row.get("point_specular_tint") is Array or row.point_specular_tint.size() != 3):
		return false
	var detail_root := root.path_join("mirror")
	var detail = JSON.parse_string(FileAccess.get_file_as_string(detail_root.path_join("mirror-material.json")))
	if not detail is Dictionary or not detail.get("authored_cube") is Dictionary \
			or detail.authored_cube.get("original_fetch") != row.detail_fetch or not detail.authored_cube.get("faces") is Array:
		return false
	var mesh: Mesh = Geometry.import_meshes(model).get("cover")
	var reflection: Cubemap = board.get("component_reflection")
	if mesh == null or reflection == null or board.get("component_reflection_fetch") != row.reflection_fetch:
		return false
	var fill := Geometry.read_dds_cube(detail_root, detail.authored_cube.faces, 256, 8)
	if fill == null:
		return false
	var shader := Shader.new()
	var flags := "#define CABINET_COVER\n#define WIDE_CABINET_COVER" if wide else "#define CABINET_COVER"
	shader.code = PCB % [", blend_mix, depth_draw_never, cull_back", flags, ""]
	var material := ShaderMaterial.new()
	material.shader = shader
	material.render_priority = Material.RENDER_PRIORITY_MIN + 1
	var samplers := ["base_color", "normal_map"] if wide else ["base_color", "specular_map", "normal_map"]
	for index in row.textures.size():
		var binding = row.textures[index]
		if not binding is Dictionary or not binding.get("file") is String or binding.file != binding.file.get_file():
			return false
		var path := root.path_join(binding.file)
		if FileAccess.get_sha256(path) != binding.get("sha256"):
			return false
		var texture := Geometry.import_base_texture(path, int(binding.get("mips", -1)))
		if texture == null:
			return false
		material.set_shader_parameter(samplers[index], texture)
	var reference_clip := _projection(row.clip)
	var reference_world := _projection(row.world)
	var basis: Array = row.normal_basis
	var reference_basis := Basis(_vec3(basis[0]), _vec3(basis[1]), _vec3(basis[2]))
	material.set_shader_parameter("original_clip", reference_clip)
	material.set_shader_parameter("original_world", reference_world)
	material.set_shader_parameter("original_normal_basis", reference_basis)
	material.set_shader_parameter("has_normal_basis", true)
	# The verified room-light cube includes the original initialization draws.
	material.set_shader_parameter("source_reflection", true)
	material.set_shader_parameter("reflection_map", reflection)
	material.set_shader_parameter("fill_environment", fill)
	if source_lighting:
		var facing_light := Geometry.vector4(row.facing_diffuse)
		var point_tint := _vec3(row.point_specular_tint)
		if not facing_light.is_finite() or facing_light.w <= 0.0 or not point_tint.is_finite():
			return false
		material.set_shader_parameter("separate_cover_lighting", true)
		material.set_shader_parameter("facing_diffuse", facing_light)
		material.set_shader_parameter("point_specular_tint", point_tint)
	if wide:
		var influence = row.get("normal_influence")
		var curve = row.get("grazing_curve")
		var base_strength := float(row.get("base_color_strength", NAN))
		if not influence is Array or influence.size() != 4 or not curve is Array or curve.size() != 2 \
				or not Geometry.vector4(influence).is_finite() or not is_finite(base_strength):
			return false
		var grazing := Vector2(float(curve[0]), float(curve[1]))
		if not grazing.is_finite():
			return false
		material.set_shader_parameter("normal_influence", Geometry.vector4(influence))
		material.set_shader_parameter("base_color_strength", base_strength)
		material.set_shader_parameter("grazing_curve", grazing)
	for key: String in ["opacity", "fill_strength", "facing_power", "specular_exponent"]:
		material.set_shader_parameter(key, row[key])
	var reference_eye := _vec3(row.eye)
	material.set_shader_parameter("eye", reference_eye)
	material.set_shader_parameter("coat_tint", _vec3(row.coat_tint))
	for key: String in ["directional", "directional_colors"]:
		material.set_shader_parameter(key, _vectors(row[key]))
	_set_point_lights(material, row)
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.material_override = material
	instance.extra_cull_margin = 10000.0
	board.viewport.add_child(instance)
	board["authored_cube"] = fill
	board["cover_pose"] = {"node": instance, "material": material, "clip": reference_clip, "world": reference_world,
		"basis": reference_basis, "applied": PackedByteArray(), "reference_eye": reference_eye,
		"eye": reference_eye}
	print("HLEIG_ACT13_BOARD_COVER_READY")
	return true

static func update_cover_eye(board: Dictionary, camera: Projection) -> void:
	var cover: Dictionary = board.get("cover_pose", {})
	if cover.is_empty():
		return
	var eye: Vector3 = cover.reference_eye
	if camera != Projection.IDENTITY:
		# The eye projects to zero X, Y and W before the perspective divide.
		var point := camera.inverse().z
		if point.is_finite() and not is_zero_approx(point.w):
			eye = Vector3(point.x, point.y, point.z) / point.w
	if not eye.is_equal_approx(cover.eye):
		cover.material.set_shader_parameter("eye", eye)
		cover.eye = eye

static func update_cover(board: Dictionary, packet: PackedByteArray, camera_reference: Projection) -> bool:
	var cover: Dictionary = board.get("cover_pose", {})
	if cover.is_empty() or cover.applied == packet:
		return false
	var world: Projection = cover.world
	var clip: Projection = cover.clip
	var basis: Basis = cover.basis
	if packet.size() == 100:
		var values := packet.to_float32_array()
		var next_world := Projection(Vector4(values[0], values[1], values[2], values[3]),
			Vector4(values[4], values[5], values[6], values[7]), Vector4(values[8], values[9], values[10], values[11]),
			Vector4(values[12], values[13], values[14], values[15]))
		var next_basis := Basis(Vector3(values[16], values[17], values[18]), Vector3(values[19], values[20], values[21]),
			Vector3(values[22], values[23], values[24]))
		if (next_world.x.is_finite() and next_world.y.is_finite() and next_world.z.is_finite()
				and next_world.w.is_finite() and next_basis.is_finite()):
			world = next_world
			clip = camera_reference * world
			basis = next_basis
	var material: ShaderMaterial = cover.material
	material.set_shader_parameter("original_clip", clip)
	material.set_shader_parameter("original_world", world)
	material.set_shader_parameter("original_normal_basis", basis)
	cover.applied = packet
	return true

static func _projection(rows: Array) -> Projection:
	return Projection(Geometry.vector4(rows[0]), Geometry.vector4(rows[1]),
		Geometry.vector4(rows[2]), Geometry.vector4(rows[3]))

static func _vec3(channels: Array) -> Vector3:
	return Vector3(channels[0], channels[1], channels[2])

static func _set_point_lights(material: ShaderMaterial, registers: Dictionary) -> void:
	material.set_shader_parameter("ambient", _vec3(registers.ambient))
	for parameter in ["point_positions", "point_scales", "point_colors"]:
		material.set_shader_parameter(parameter, _vectors(registers[parameter]))

static func _vectors(values: Array) -> PackedVector3Array:
	var vectors := PackedVector3Array()
	for channels: Array in values:
		vectors.append(_vec3(channels))
	return vectors
