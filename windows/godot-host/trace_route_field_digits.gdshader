shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, shadows_disabled, fog_disabled, depth_test_disabled, depth_draw_never;

uniform mat4 source_camera;
uniform vec4 field_rect;
uniform vec3 uv_rows[6];
uniform sampler2D digit_atlas : filter_linear_mipmap, repeat_enable;
uniform sampler2D scan_mask : filter_linear, repeat_enable;
uniform vec3 backing_color;
uniform vec3 tint_color;
uniform vec3 gain;
uniform float alpha_reference;
varying vec4 atlas_uv;
varying vec2 scan_uv;

void vertex() {
	vec4 clip = source_camera * MODEL_MATRIX * vec4(VERTEX, 1.0);
	vec2 span = field_rect.zw - field_rect.xy;
	vec2 middle = field_rect.xy + field_rect.zw - vec2(1.0);
	POSITION = vec4(clip.xy * vec2(span.x, -span.y) +
		clip.w * (middle + vec2(1.0 / 1280.0, 1.0 / 720.0)), clip.w - clip.z, clip.w);
	vec3 uv0 = vec3(UV, 1.0);
	vec3 uv1 = vec3(UV2, 1.0);
	atlas_uv = vec4(dot(uv_rows[0], uv0), 1.0 - dot(uv_rows[1], uv0),
		dot(uv_rows[2], uv1), 1.0 - dot(uv_rows[3], uv1));
	scan_uv = vec2(dot(uv_rows[4], uv1), 1.0 - dot(uv_rows[5], uv1));
}

void fragment() {
	vec2 uv = (FRAGCOORD.xy - vec2(0.5)) / vec2(1280.0, 720.0);
	float alpha = textureLod(scan_mask, scan_uv, 0.0).a * gain.y;
	if (alpha < alpha_reference || any(lessThan(uv, field_rect.xy)) || any(greaterThanEqual(uv, field_rect.zw))) {
		discard;
	}
	vec4 detail = texture(digit_atlas, atlas_uv.zw);
	vec4 base = texture(digit_atlas, atlas_uv.xy);
	vec3 rgb = mix(mix(backing_color, detail.rgb, detail.a), base.rgb, base.a);
	vec3 encoded = clamp(mix(rgb, tint_color, gain.z) * gain.x * alpha, vec3(0.0), vec3(1.0));
	ALBEDO = OUTPUT_IS_SRGB ? encoded : mix(encoded / 12.92, pow((encoded + vec3(0.055)) / 1.055, vec3(2.4)),
		step(vec3(0.04045), encoded));
	ALPHA = 1.0;
}
