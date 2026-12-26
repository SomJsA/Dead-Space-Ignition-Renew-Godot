uniform mat4 source_clip;
uniform vec4 mesh_tint;
uniform float alpha_reference;

#ifdef OPENING_EMISSION
uniform mat4 source_model;
uniform vec4 eye;
uniform vec2 fade;
#else
uniform vec4 field_rect;
#endif
varying vec4 interpolated_color;

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	interpolated_color = mesh_tint * COLOR;
#ifdef OPENING_EMISSION
	POSITION = vec4(clip.x, -clip.y, clip.w - clip.z, clip.w);
	float distance_to_eye = length(source_model * vec4(VERTEX, 1.0) - eye);
	interpolated_color.a *= 1.0 - clamp(distance_to_eye * fade.x + fade.y, 0.0, 1.0);
#else
	vec2 span = field_rect.zw - field_rect.xy;
	vec2 middle = field_rect.xy + field_rect.zw - vec2(1.0);
	POSITION = vec4(clip.xy * vec2(span.x, -span.y) + clip.w * (middle + vec2(1.0 / 1280.0, 1.0 / 720.0)),
		clip.w - clip.z, clip.w);
#endif
}

void fragment() {
	if (interpolated_color.a < alpha_reference) {
		discard;
	}
#ifndef OPENING_EMISSION
	vec2 pixel = (FRAGCOORD.xy - vec2(0.5)) / vec2(1280.0, 720.0);
	if (any(lessThan(pixel, field_rect.xy)) || any(greaterThanEqual(pixel, field_rect.zw))) {
		discard;
	}
	ALPHA = interpolated_color.a;
#ifdef TRACE_FIELD_CIRCUIT
	// Preserve the encoded framebuffer's low-opacity additive plate on linear render targets.
	if (!OUTPUT_IS_SRGB) {
		ALPHA *= 0.15;
	}
#endif
#endif
	vec3 encoded = clamp(interpolated_color.rgb, vec3(0.0), vec3(1.0));
	ALBEDO = OUTPUT_IS_SRGB ? encoded : mix(encoded / 12.92, pow((encoded + vec3(0.055)) / 1.055, vec3(2.4)),
		step(vec3(0.04045), encoded));
}
