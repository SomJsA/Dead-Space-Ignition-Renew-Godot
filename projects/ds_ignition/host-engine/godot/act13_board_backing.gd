extends RefCounted

const Geometry = preload("res://act13_captured_geometry.gd")
const DRAW := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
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
	POSITION = vec4(clip.x, -clip.y, clip.w - 2.0 * clip.z, clip.w);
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
	ALBEDO = surface * illumination + highlights;
}
"""
const PANEL := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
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
	POSITION = vec4(clip.x, -clip.y, clip.w - 2.0 * clip.z, clip.w);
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
	ALBEDO = mix(emissive_dark, emissive_bright, mask) * base_gain
		+ mix(tint, lit_tint, mask) * illumination * light_scale;
}
"""
const PCB := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled%s;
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
	POSITION = vec4(clip.x, -clip.y, clip.w - 2.0 * clip.z, clip.w);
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
	vec2 xy = vec2(2.0 * encoded.g - 1.0, 1.0 - 2.0 * encoded.r * encoded.a);
	float z = sqrt(abs(1.0 - dot(xy, xy)));
	vec3 normal = normalize(source_bitangent * xy.x + source_tangent * xy.y + source_normal * z);
	vec3 reflected = reflect(normalize(world_position - eye), normal);
	vec3 illumination = cell_color ? vertex_tint : ambient + vec3(base_gain);
	vec3 environment = source_reflection ? texture(reflection_map, reflected).rgb : vec3(0.16);
	vec3 specular = texture(specular_map, UV).rgb;
	vec3 highlights = specular * environment;
	for (int i = 0; i < 3; ++i) {
		illumination += clamp(directional_colors[i] * dot(normal, directional[i]), 0.0, 1.0);
	}
	for (int i = 0; i < 2; ++i) {
		vec3 light = normalize((point_positions[i] - world_position) * point_scales[i]);
		illumination += clamp(point_colors[i] * dot(normal, light), 0.0, 1.0);
		highlights += specular * point_colors[i] * pow(clamp(dot(reflected, light), 0.0, 1.0), specular_exponent);
	}
	vec4 diffuse = texture(base_color, UV);
	ALBEDO = diffuse.rgb * illumination + highlights;
	%s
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
	pcb_shader.code = PCB % ["", ""]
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
					translucent_pcb.code = PCB % [", depth_draw_never, blend_mix", "ALPHA = diffuse.a;"]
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
	print("HLEIG_ACT13_BOARD_BACKING_READY draws=%d textures=%d" % [materials.size(), textures.size()])
	if reflection != null:
		print("HLEIG_ACT13_PCB_REFLECTION_READY")
	board["premultiplied"] = premultiplied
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
