shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;

#include "res://act13_render_space.gdshaderinc"


global uniform mat4 act13_camera_delta;
uniform mat4 original_clip;
uniform mat4 world_matrix;
uniform mat3 normal_basis;
uniform float v_origin;
uniform sampler2D base_map : filter_linear_mipmap, repeat_enable;
uniform samplerCube reflection_map : filter_linear;
uniform bool source_reflection = false;
uniform vec3 eye;
uniform vec3 directions[3];
uniform vec3 directional_colors[3];
uniform vec3 point_positions[2];
uniform vec3 point_scales[2];
uniform vec3 point_colors[2];
uniform vec4 specular;
uniform float diffuse_gain;
varying vec3 world_position;
varying vec3 source_normal;

void vertex() {
	vec4 point = vec4(VERTEX, 1.0);
	vec4 clip = act13_camera_delta * original_clip * point;
	POSITION = vec4(clip.x, -clip.y, act13_clip_z(clip, CLIP_SPACE_FAR), clip.w);
	world_position = (world_matrix * point).xyz;
	source_normal = normalize(normal_basis * normalize(NORMAL));
}

void fragment() {
	vec3 base = texture(base_map, vec2(UV.x, v_origin - UV.y)).rgb;
	vec3 normal = normalize(source_normal);
	vec3 reflected = reflect(normalize(world_position - eye), normal);
	vec3 illumination = vec3(0.0);
	vec3 reflection = source_reflection ? texture(reflection_map, reflected).rgb : vec3(0.0);
	for (int i = 0; i < 3; i++) {
		illumination += clamp(directional_colors[i] * dot(normal, directions[i]), 0.0, 1.0);
	}
	for (int i = 0; i < 2; i++) {
		vec3 light = normalize((point_positions[i] - world_position) * point_scales[i]);
		illumination += clamp(point_colors[i] * dot(normal, light), 0.0, 1.0);
		reflection += point_colors[i] * pow(clamp(dot(reflected, light), 0.0, 1.0), specular.w);
	}
	vec3 color = clamp(base * illumination * diffuse_gain + reflection * specular.rgb, 0.0, 1.0);
	ALBEDO = act13_output_color(color, OUTPUT_IS_SRGB);
}
