shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

#include "res://system_override_display_space.gdshaderinc"

uniform mat4 original_camera_clip;
uniform bool zero_to_one_clip = false;
uniform vec4 original_shell_color;
uniform vec4 original_ambient;
uniform vec4 original_direction_a;
uniform vec4 original_direction_b;
uniform vec4 original_direction_c;
uniform vec4 original_light_a;
uniform vec4 original_light_b;
uniform vec4 original_light_c;

varying vec3 source_normal;

void vertex() {
	vec4 clip = original_camera_clip * vec4(VERTEX, 1.0);
	POSITION = display_position(clip, zero_to_one_clip);
	source_normal = NORMAL;
}

void fragment() {
	vec3 lighting = original_ambient.rgb
		+ clamp(dot(source_normal, original_direction_a.xyz) * original_light_a.rgb, vec3(0), vec3(1))
		+ clamp(dot(source_normal, original_direction_b.xyz) * original_light_b.rgb, vec3(0), vec3(1))
		+ clamp(dot(source_normal, original_direction_c.xyz) * original_light_c.rgb, vec3(0), vec3(1));
	ALBEDO = display_color(COLOR.rgb * original_shell_color.rgb * lighting, OUTPUT_IS_SRGB);
	ALPHA = COLOR.a * original_shell_color.a;
}
