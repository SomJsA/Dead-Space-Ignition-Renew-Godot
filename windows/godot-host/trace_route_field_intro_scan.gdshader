shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, depth_test_disabled, depth_draw_never;

uniform mat4 source_clip;
uniform vec3 uv_rows[2];
uniform sampler2D scan_atlas : filter_linear, repeat_enable;
uniform vec2 crop_origin;
uniform vec2 crop_extent;
uniform float opacity;
uniform float gain;
uniform float alpha_reference;
uniform bool coverage_pass;

varying vec2 scan_uv;
varying vec4 tint;

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	vec2 full_size = vec2(1280.0, 720.0);
	vec2 extent = crop_extent * vec2(2.0, 1.0);
	vec2 shift = vec2(float(coverage_pass) * crop_extent.x, 0.0);
	vec2 offset = (full_size + vec2(1.0) - 2.0 * crop_origin + 2.0 * shift) / extent - vec2(1.0);
	POSITION = vec4(vec2(clip.x, -clip.y) * (full_size / extent) + clip.w * offset, clip.w - clip.z, clip.w);
	vec3 uv = vec3(UV, 1.0);
	scan_uv = vec2(dot(uv_rows[0], uv), 1.0 - dot(uv_rows[1], uv));
	tint = COLOR;
}

void fragment() {
	float pane_x = FRAGCOORD.x - float(coverage_pass) * crop_extent.x;
	float coverage = tint.a * opacity;
	if (pane_x < 0.0 || pane_x >= crop_extent.x || coverage < alpha_reference) {
		discard;
	}
	vec3 encoded = coverage_pass ? vec3(coverage) : texture(scan_atlas, scan_uv).rgb * tint.rgb * gain;
	ALBEDO = OUTPUT_IS_SRGB ? encoded : mix(encoded / 12.92, pow((encoded + vec3(0.055)) / 1.055, vec3(2.4)),
		step(vec3(0.04045), encoded));
}
