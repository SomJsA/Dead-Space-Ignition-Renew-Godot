shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, depth_test_disabled, depth_draw_never;

uniform mat4 source_clip;
uniform vec4 source_scissor;
uniform vec4 crop;
uniform sampler2D shade_atlas : filter_linear_mipmap, repeat_enable;
uniform float alpha_scale;
uniform float alpha_test;

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	vec2 offset = (vec2(1281.0, 721.0) - 2.0 * crop.xy) / crop.zw - vec2(1.0);
	POSITION = vec4(clip.xy * (vec2(1280.0, -720.0) / crop.zw) + clip.w * offset, clip.w - clip.z, clip.w);
}

void fragment() {
	vec2 pixel = FRAGCOORD.xy + crop.xy;
	float strength = texture(shade_atlas, UV).a * alpha_scale;
	if (strength < alpha_test || any(lessThan(pixel, source_scissor.xy)) || any(greaterThanEqual(pixel, source_scissor.zw))) {
		discard;
	}
	float mask = OUTPUT_IS_SRGB ? strength : (strength <= 0.04045 ? strength / 12.92 : pow((strength + 0.055) / 1.055, 2.4));
	ALBEDO = vec3(mask);
}
