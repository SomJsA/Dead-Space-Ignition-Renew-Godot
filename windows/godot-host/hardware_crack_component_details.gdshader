shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;

#include "res://act13_render_space.gdshaderinc"

global uniform mat4 act13_camera_delta;
uniform mat4 original_clip;
uniform vec4 uv_u;
uniform vec4 uv_v;
uniform float v_origin;
uniform sampler2D base_map : filter_linear_mipmap, repeat_enable;
uniform vec3 directions[3];
uniform vec3 directional_colors[3];
uniform vec3 point_positions[2];
uniform vec3 point_scales[2];
uniform vec3 point_colors[2];
uniform float base_gain;
uniform bool vertex_colors;
varying vec3 object_position;
varying vec3 object_normal;
varying vec2 source_uv;

void vertex() {
	vec4 clip = act13_camera_delta * original_clip * vec4(VERTEX, 1.0);
	POSITION = vec4(clip.x, -clip.y, act13_clip_z(clip, CLIP_SPACE_FAR), clip.w);
	object_position = VERTEX;
	object_normal = normalize(NORMAL);
	source_uv = vec2(dot(UV, uv_u.xy) + uv_u.z, v_origin - dot(UV, uv_v.xy) - uv_v.z);
}

void fragment() {
	vec3 modulation = vec3(base_gain);
	vec3 normal = normalize(object_normal);
	for (int index = 0; index < 3; index++) {
		modulation += clamp(directional_colors[index] * dot(normal, directions[index]), 0.0, 1.0);
	}
	for (int index = 0; index < 2; index++) {
		vec3 light = normalize((point_positions[index] - object_position) * point_scales[index]);
		modulation += clamp(point_colors[index] * dot(normal, light), 0.0, 1.0);
	}
	if (vertex_colors) {
		modulation += COLOR.rgb;
	}
	ALBEDO = act13_output_color(clamp(texture(base_map, source_uv).rgb * modulation, 0.0, 1.0), OUTPUT_IS_SRGB);
}
