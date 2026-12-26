shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, shadows_disabled, fog_disabled, depth_test_disabled, depth_draw_never;

uniform mat4 source_clip;
uniform vec4 field_rect;
uniform vec3 uv_rows[2];
uniform sampler2D label_atlas : filter_linear_mipmap, repeat_enable;
uniform sampler2D sign_atlas : filter_linear_mipmap, repeat_enable;
uniform bool dual_atlas = false;
uniform float stripe_gain = 0.0;
uniform float gain;
uniform float alpha_reference;

varying vec2 atlas_uv;
varying vec2 sign_uv;
varying vec4 tint;

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	vec2 span = field_rect.zw - field_rect.xy;
	vec2 middle = field_rect.xy + field_rect.zw - vec2(1.0);
	POSITION = vec4(clip.xy * vec2(span.x, -span.y) +
		clip.w * (middle + vec2(1.0 / 1280.0, 1.0 / 720.0)), clip.w - clip.z, clip.w);
	vec3 uv = vec3(UV, 1.0);
	atlas_uv = vec2(dot(uv_rows[0], uv), 1.0 - dot(uv_rows[1], uv));
	sign_uv = UV;
	tint = COLOR;
}

void fragment() {
	vec2 span = field_rect.zw - field_rect.xy;
	vec4 label = textureGrad(label_atlas, atlas_uv, dFdx(atlas_uv) * span.x, dFdy(atlas_uv) * span.y);
	if (dual_atlas) {
		vec4 sign = textureGrad(sign_atlas, sign_uv, dFdx(sign_uv) * span.x, dFdy(sign_uv) * span.y);
		label = vec4(sign.rgb + label.rgb * stripe_gain, sign.a);
	}
	vec2 point = (FRAGCOORD.xy - vec2(0.5)) / vec2(1280.0, 720.0);
	float alpha = label.a * tint.a;
	if (alpha < alpha_reference || any(lessThan(point, field_rect.xy)) || any(greaterThanEqual(point, field_rect.zw))) {
		discard;
	}
	vec3 encoded = clamp(label.rgb * gain * tint.rgb, vec3(0.0), vec3(1.0));
	ALBEDO = OUTPUT_IS_SRGB ? encoded : mix(encoded / 12.92, pow((encoded + vec3(0.055)) / vec3(1.055), vec3(2.4)),
		step(vec3(0.04045), encoded));
	ALPHA = alpha;
}
