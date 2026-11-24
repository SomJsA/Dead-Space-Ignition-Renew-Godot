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

static func attach(root: String, board: Dictionary) -> bool:
	var manifest = JSON.parse_string(FileAccess.get_file_as_string(root.path_join("board-backing.json")))
	var model := root.path_join("board-backing.glb")
	if not manifest is Dictionary or manifest.get("schema") != 1 \
			or manifest.get("board_capture_sha256") != board.capture_sha256 \
			or FileAccess.get_sha256(model) != manifest.get("model_sha256") \
			or not manifest.get("draws") is Array or manifest.draws.size() != 4:
		return false
	var meshes := Geometry.import_meshes(model)
	var textures := {}
	var shader := Shader.new()
	shader.code = DRAW
	var materials: Array[ShaderMaterial] = []
	for row: Dictionary in manifest.draws:
		if not meshes.has(row.mesh):
			return false
		var material := ShaderMaterial.new()
		material.shader = shader
		if not row.textures is Array or row.textures.size() not in [0, 2]:
			return false
		for index in row.textures.size():
			var binding: Dictionary = row.textures[index]
			var file: String = binding.file
			if not textures.has(file):
				var path := root.path_join(file)
				if file != file.get_file() or FileAccess.get_sha256(path) != binding.sha256:
					return false
				var texture := Geometry.import_base_texture(path)
				if texture == null:
					return false
				textures[file] = texture
			material.set_shader_parameter("base_color" if index == 0 else "specular_map", textures[file])
		material.set_shader_parameter("original_clip", _projection(row.clip))
		material.set_shader_parameter("original_world", _projection(row.world))
		material.set_shader_parameter("textured", not row.textures.is_empty())
		material.set_shader_parameter("tint", Vector3(row.tint[0], row.tint[1], row.tint[2]))
		material.set_shader_parameter("base_gain", row.base_gain)
		for parameter in ["directional", "directional_colors"]:
			var light := PackedVector3Array()
			for channels: Array in row[parameter]:
				light.append(Vector3(channels[0], channels[1], channels[2]))
			material.set_shader_parameter(parameter, light)
		materials.append(material)
	for index in materials.size():
		var instance := MeshInstance3D.new()
		instance.mesh = meshes[manifest.draws[index].mesh]
		instance.material_override = materials[index]
		instance.extra_cull_margin = 10000.0
		board.viewport.add_child(instance)
	print("HLEIG_ACT13_BOARD_BACKING_READY draws=%d textures=%d" % [materials.size(), textures.size()])
	return true

static func _projection(rows: Array) -> Projection:
	return Projection(Geometry.vector4(rows[0]), Geometry.vector4(rows[1]),
		Geometry.vector4(rows[2]), Geometry.vector4(rows[3]))
