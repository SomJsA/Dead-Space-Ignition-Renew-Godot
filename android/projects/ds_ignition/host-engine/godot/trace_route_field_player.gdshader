shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, shadows_disabled, fog_disabled, depth_test_disabled, depth_draw_never;

uniform mat4 source_clip;
uniform vec4 field_rect;
uniform vec2 crop_origin;
uniform vec2 target_size = vec2(64.0);
uniform sampler2D player_atlas : filter_linear, repeat_enable;
uniform float color_gain = 1.0;
uniform float alpha_reference = 0.0;

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	vec2 span = field_rect.zw - field_rect.xy;
	vec2 middle = field_rect.xy + field_rect.zw - vec2(1.0);
	vec2 dimensions = vec2(1280.0, 720.0);
	vec2 screen_clip = clip.xy * vec2(span.x, -span.y) + clip.w * (middle + vec2(1.0) / dimensions);
	vec2 offset = (dimensions - 2.0 * crop_origin) / target_size - vec2(1.0);
	POSITION = vec4(screen_clip * dimensions / target_size + clip.w * offset, clip.w - clip.z, clip.w);
}

void fragment() {
	vec4 src = texture(player_atlas, UV);
	vec2 uv = (FRAGCOORD.xy + crop_origin - vec2(0.5)) / vec2(1280.0, 720.0);
	if (src.a < alpha_reference || any(lessThan(uv, field_rect.xy)) || any(greaterThanEqual(uv, field_rect.zw))) {
		discard;
	}
	vec3 encoded = clamp(src.rgb * (color_gain * src.a), vec3(0.0), vec3(1.0));
	ALBEDO = OUTPUT_IS_SRGB ? encoded : mix(encoded / 12.92, pow((encoded + vec3(0.055)) / 1.055, vec3(2.4)),
		step(vec3(0.04045), encoded));
	ALPHA = 1.0;
}
