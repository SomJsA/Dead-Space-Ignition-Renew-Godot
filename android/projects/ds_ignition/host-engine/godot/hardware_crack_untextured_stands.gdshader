shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;

#include "res://act13_render_space.gdshaderinc"


global uniform mat4 act13_camera_delta;
uniform mat4 original_clip;
uniform vec3 directions[3];
uniform vec3 directional_colors[3];
uniform vec3 point_positions[2];
uniform vec3 point_scales[2];
uniform vec3 point_colors[2];
uniform vec3 ambient;
uniform vec3 tint;
uniform vec3 emission = vec3(0.0);
varying vec3 local_position;
varying vec3 source_normal;

void vertex() {
	vec4 clip = act13_camera_delta * original_clip * vec4(VERTEX, 1.0);
	POSITION = vec4(clip.x, -clip.y, act13_clip_z(clip, CLIP_SPACE_FAR), clip.w);
	local_position = VERTEX;
	source_normal = normalize(NORMAL);
}

void fragment() {
	vec3 normal = normalize(source_normal);
	vec3 light = ambient;
	for (int i = 0; i < 3; i++) {
		light += clamp(directional_colors[i] * dot(normal, directions[i]), 0.0, 1.0);
	}
	for (int i = 0; i < 2; i++) {
		vec3 direction = normalize((point_positions[i] - local_position) * point_scales[i]);
		light += clamp(point_colors[i] * dot(normal, direction), 0.0, 1.0);
	}
	ALBEDO = act13_output_color(clamp(COLOR.rgb * tint * light + emission, 0.0, 1.0), OUTPUT_IS_SRGB);
}
