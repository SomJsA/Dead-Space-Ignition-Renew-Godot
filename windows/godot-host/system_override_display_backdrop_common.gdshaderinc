#include "res://system_override_display_space.gdshaderinc"

uniform mat4 original_camera_clip;
uniform bool zero_to_one_clip = false;
uniform sampler2D original_material : filter_linear, repeat_enable;
uniform sampler2D original_backdrop : filter_linear, repeat_enable;
uniform vec4 scan_u;
uniform vec4 scan_v;
uniform vec4 backdrop_u;
uniform vec4 backdrop_v;
uniform float flip_v;
uniform float fragment_gain;
uniform float brightness;
uniform float scanline_mix;
uniform float original_opacity;

varying vec2 scan_uv;
varying vec2 backdrop_uv;

void vertex() {
	vec4 clip = original_camera_clip * vec4(VERTEX, 1.0);
	POSITION = display_position(clip, zero_to_one_clip);
	scan_uv = vec2(dot(scan_u.xyz, vec3(UV, 1.0)), flip_v - dot(scan_v.xyz, vec3(UV, 1.0)));
	backdrop_uv = vec2(dot(backdrop_u.xyz, vec3(UV2, 1.0)), flip_v - dot(backdrop_v.xyz, vec3(UV2, 1.0)));
}

void fragment() {
	vec3 scanline = mix(vec3(1.0), texture(original_material, scan_uv).rgb, scanline_mix);
	vec3 base = texture(original_backdrop, backdrop_uv).rgb;
	ALBEDO = display_color(base * scanline * COLOR.rgb * (brightness * fragment_gain), OUTPUT_IS_SRGB);
	ALPHA = COLOR.a * original_opacity;
}
