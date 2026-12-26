render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

#include "res://system_override_display_space.gdshaderinc"

uniform mat4 original_camera_clip;
uniform bool zero_to_one_clip = false;
uniform sampler2D original_material : filter_linear, repeat_enable;
uniform sampler2D original_grid : GRID_FILTER, repeat_disable;
uniform float fragment_gain;
uniform float brightness = 1.0;
uniform bool live_scanline = false;
uniform vec4 scan_u;
uniform vec4 scan_v;
uniform float flip_v = 1.0;
uniform float scanline_mix;

varying vec2 scan_uv;

void vertex() {
	vec4 clip = original_camera_clip * vec4(VERTEX, 1.0);
	POSITION = display_position(clip, zero_to_one_clip);
	scan_uv = live_scanline ? vec2(dot(scan_u.xyz, vec3(UV, 1.0)),
		flip_v - dot(scan_v.xyz, vec3(UV, 1.0))) : UV;
}

void fragment() {
	vec4 grid = texture(original_grid, UV2);
	vec3 scanline = mix(vec3(1.0), texture(original_material, scan_uv).rgb, scanline_mix);
	ALBEDO = display_color(grid.rgb * scanline * COLOR.rgb * (brightness * fragment_gain), OUTPUT_IS_SRGB);
	ALPHA = grid.a * COLOR.a;
}
