shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, depth_draw_opaque;

uniform mat4 source_clip;
uniform vec4 source_scissor;
uniform bool cutout_cabinet;
uniform sampler2D cabinet_coverage : filter_linear, repeat_disable;
uniform vec3 coverage_rows[2];
uniform float alpha_test;
uniform bool signed_ndc_depth;

varying vec2 coverage_uv;
varying float alpha;

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	// The native downsample selects the first of the two full-size depth samples.
	vec2 sample_offset = vec2(1.5 / 1280.0, 1.5 / 720.0) * clip.w;
	float depth_clip = clip.w - clip.z;
	if (signed_ndc_depth) {
		depth_clip = 2.0 * depth_clip - clip.w;
	}
	POSITION = vec4(vec2(clip.x, -clip.y) + sample_offset, depth_clip, clip.w);
	vec3 coordinate = vec3(CUSTOM0.xy, 1.0);
	coverage_uv = vec2(dot(coordinate, coverage_rows[0]), 1.0 - dot(coordinate, coverage_rows[1]));
	alpha = COLOR.a;
}

void fragment() {
	vec2 pixel = FRAGCOORD.xy;
	if (any(lessThan(pixel, source_scissor.xy)) || any(greaterThanEqual(pixel, source_scissor.zw))) {
		discard;
	}
	if (cutout_cabinet && alpha * texture(cabinet_coverage, coverage_uv).a < alpha_test) {
		discard;
	}
	// Keep the cabinet's near-coplanar depths distinct in the shared RGB8 view.
	uint depth = uint(round(clamp(FRAGCOORD.z, 0.0, 0.007812499) * 2147483648.0));
	vec3 encoded = vec3(float((depth >> 16u) & 255u), float((depth >> 8u) & 255u), float(depth & 255u)) / 255.0;
	ALBEDO = OUTPUT_IS_SRGB ? encoded : mix(encoded / 12.92, pow((encoded + vec3(0.055)) / 1.055, vec3(2.4)),
		step(vec3(0.04045), encoded));
}
