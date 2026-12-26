shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, depth_test_disabled, depth_draw_never;

uniform mat4 source_clip;
uniform sampler2D matte_atlas : filter_linear, repeat_enable;
uniform vec2 crop_origin;
uniform vec2 crop_extent;
uniform vec3 uv_rows[2];
uniform float color_gain;
uniform float alpha_scale;
uniform float alpha_reference;
varying vec4 tint;
varying vec2 atlas_uv;

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	vec2 size = vec2(1280.0, 720.0);
	vec2 scale = size / crop_extent;
	vec2 offset = (size + vec2(1.0) - 2.0 * crop_origin) / crop_extent - vec2(1.0);
	POSITION = vec4(vec2(clip.x, -clip.y) * scale + clip.w * offset, clip.w - clip.z, clip.w);
	vec3 uv = vec3(UV, 1.0);
	atlas_uv = vec2(dot(uv_rows[0], uv), 1.0 - dot(uv_rows[1], uv));
	tint = COLOR;
}

void fragment() {
	float alpha = tint.a * alpha_scale;
	if (alpha < alpha_reference) {
		discard;
	}
	vec3 rgb = texture(matte_atlas, atlas_uv).rgb;
	vec3 encoded = clamp(rgb * tint.rgb * color_gain * alpha, vec3(0.0), vec3(1.0));
	ALBEDO = OUTPUT_IS_SRGB ? encoded : mix(encoded / 12.92, pow((encoded + vec3(0.055)) / 1.055, vec3(2.4)),
		step(vec3(0.04045), encoded));
}
