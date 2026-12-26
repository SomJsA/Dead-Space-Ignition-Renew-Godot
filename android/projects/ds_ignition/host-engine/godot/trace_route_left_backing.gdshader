shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, depth_test_disabled, depth_draw_never;

uniform mat4 source_clip;
uniform vec4 source_scissor;
uniform float alpha_scale;
uniform float alpha_test;
varying float opacity;

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	// Preserve the half-pixel shift from the main attachment after cropping to its left quarter.
	POSITION = vec4(clip.x * 4.0 + clip.w * (3.0 + 1.0 / 320.0),
		-clip.y + clip.w / 720.0, clip.w - clip.z, clip.w);
	opacity = COLOR.a * alpha_scale;
}

void fragment() {
	vec2 pixel = FRAGCOORD.xy;
	if (opacity < alpha_test || any(lessThan(pixel, source_scissor.xy)) ||
			any(greaterThanEqual(pixel, source_scissor.zw))) {
		discard;
	}
	float mask = opacity <= 0.04045 ? opacity / 12.92 : pow((opacity + 0.055) / 1.055, 2.4);
	ALBEDO = vec3(mask);
}
