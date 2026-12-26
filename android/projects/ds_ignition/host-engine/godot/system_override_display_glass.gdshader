shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

#include "res://system_override_display_space.gdshaderinc"

uniform mat4 original_camera_clip;
uniform bool zero_to_one_clip = false;
uniform sampler2D original_material : filter_linear_mipmap, repeat_enable;
uniform vec4 native_uv_u;
uniform vec4 native_uv_v;
uniform bool native_lighting = false;
uniform float fragment_gain = 1.0;
uniform float original_opacity;
uniform float alpha_test_reference = 0.0;
uniform bool use_compatibility_curve = false;
uniform sampler2D compatibility_curve : filter_linear, repeat_disable;
uniform vec4 original_ambient;
uniform vec4 original_direction_a;
uniform vec4 original_direction_b;
uniform vec4 original_direction_c;
uniform vec4 original_light_a;
uniform vec4 original_light_b;
uniform vec4 original_light_c;

varying vec3 source_normal;
varying vec2 source_uv;

void vertex() {
	vec4 clip = original_camera_clip * vec4(VERTEX, 1.0);
	POSITION = display_position(clip, zero_to_one_clip);
	source_uv = vec2(dot(native_uv_u.xyz, vec3(UV, 1.0)), dot(native_uv_v.xyz, vec3(UV, 1.0)));
	source_normal = NORMAL;
}

float compatibility_input(float code) {
	vec2 uv = vec2((clamp(code, 0.0, 1.0) * 255.0 + 0.5) / 256.0, 0.5);
	vec2 bytes = texture(compatibility_curve, uv).rg;
	return (bytes.r * 256.0 + bytes.g) / 257.0;
}

void fragment() {
	vec4 base = texture(original_material, source_uv);
	vec3 lighting = vec3(1.0);
	if (native_lighting) {
		lighting = original_ambient.rgb
			+ clamp(dot(source_normal, original_direction_a.xyz) * original_light_a.rgb, vec3(0.0), vec3(1.0))
			+ clamp(dot(source_normal, original_direction_b.xyz) * original_light_b.rgb, vec3(0.0), vec3(1.0))
			+ clamp(dot(source_normal, original_direction_c.xyz) * original_light_c.rgb, vec3(0.0), vec3(1.0));
	}
	float alpha = base.a * original_opacity;
	if (alpha < alpha_test_reference) {
		discard;
	}
	vec3 color = base.rgb * lighting * fragment_gain;
	if (use_compatibility_curve) {
		color = vec3(compatibility_input(color.r), compatibility_input(color.g), compatibility_input(color.b));
	}
	ALBEDO = display_color(color, OUTPUT_IS_SRGB);
	ALPHA = alpha;
}
