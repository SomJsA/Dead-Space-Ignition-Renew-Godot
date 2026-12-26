shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

#include "res://system_override_display_space.gdshaderinc"

uniform mat4 original_camera_clip;
uniform bool use_native_uv = false;
uniform vec4 native_uv_u;
uniform vec4 native_uv_v;
varying vec2 surface_uv;
uniform bool zero_to_one_clip = false;
uniform sampler2D original_material : filter_linear_mipmap, repeat_enable;
uniform float fragment_gain;
uniform float original_opacity;

void vertex() {
	vec4 clip = original_camera_clip * vec4(VERTEX, 1.0);
	POSITION = display_position(clip, zero_to_one_clip);
	surface_uv = use_native_uv ? vec2(dot(native_uv_u.xyz, vec3(UV, 1.0)),
		dot(native_uv_v.xyz, vec3(UV, 1.0))) : UV;
}

void fragment() {
	vec4 source = texture(original_material, surface_uv);
	ALBEDO = display_color(source.rgb * fragment_gain, OUTPUT_IS_SRGB);
	ALPHA = source.a * original_opacity;
}
