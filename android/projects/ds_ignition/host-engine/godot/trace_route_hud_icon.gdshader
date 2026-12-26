shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, depth_test_disabled, depth_draw_never;

uniform mat4 source_clip;
uniform vec4 source_scissor;
uniform sampler2D icon_layer : filter_linear, repeat_enable;
uniform sampler2D icon_atlas_mipped : filter_linear_mipmap, repeat_disable;
uniform bool use_mipped_atlas;
uniform float color_gain = 1.0;
uniform float alpha_test = 0.0;
uniform bool coverage_pass;
uniform bool button_ring;
uniform vec3 button_light = vec3(1.0);
uniform float button_alpha = 1.0;
varying vec4 tint;

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	float offset = 1.0 + 1.0 / 640.0 + float(coverage_pass);
	POSITION = vec4(clip.x * 2.0 + clip.w * offset, -clip.y + clip.w / 720.0, clip.w - clip.z, clip.w);
	tint = COLOR;
}

void fragment() {
	vec2 pixel = FRAGCOORD.xy - vec2(float(coverage_pass) * 320.0, 0.0);
	if (any(lessThan(pixel, source_scissor.xy)) || any(greaterThanEqual(pixel, source_scissor.zw)) || pixel.x >= 320.0) {
		discard;
	}
	vec4 atlas = use_mipped_atlas ? texture(icon_atlas_mipped, UV) : texture(icon_layer, UV);
	vec4 icon = atlas * (button_ring ? vec4(button_light, button_alpha) : tint);
	if (icon.a < alpha_test) {
		discard;
	}
	vec3 encoded = coverage_pass ? vec3(icon.a) : clamp(icon.rgb * color_gain, vec3(0.0), vec3(1.0));
	ALBEDO = OUTPUT_IS_SRGB ? encoded : mix(encoded / 12.92, pow((encoded + vec3(0.055)) / 1.055, vec3(2.4)),
		step(vec3(0.04045), encoded));
}
