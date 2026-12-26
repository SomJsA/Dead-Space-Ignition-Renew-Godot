shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, depth_test_disabled, depth_draw_never;

uniform mat4 source_clip;
uniform vec4 field_rect;
varying vec3 source_rgb;

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	vec2 span = field_rect.zw - field_rect.xy;
	vec2 middle = field_rect.xy + field_rect.zw - vec2(1.0);
	POSITION = vec4(clip.xy * vec2(span.x, -span.y) +
		clip.w * (middle + vec2(1.0 / 1280.0, 1.0 / 720.0)), clip.w - clip.z, clip.w);
	source_rgb = COLOR.rgb;
}

void fragment() {
	vec2 uv = (FRAGCOORD.xy - vec2(0.5)) / vec2(1280.0, 720.0);
	if (any(lessThan(uv, field_rect.xy)) || any(greaterThanEqual(uv, field_rect.zw))) {
		discard;
	}
	ALBEDO = OUTPUT_IS_SRGB ? source_rgb : mix(source_rgb / 12.92, pow((source_rgb + vec3(0.055)) / 1.055, vec3(2.4)),
		step(vec3(0.04045), source_rgb));
}
