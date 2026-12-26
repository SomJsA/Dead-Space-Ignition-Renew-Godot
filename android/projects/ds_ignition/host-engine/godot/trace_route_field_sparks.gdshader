shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, shadows_disabled, fog_disabled, depth_test_disabled, depth_draw_never;

uniform mat4 source_camera;
uniform vec4 field_rect;
uniform vec2 target_size = vec2(1280.0, 720.0);
uniform sampler2D spark_atlas : filter_linear_mipmap, repeat_enable;
uniform float gain;
uniform float alpha_reference;
varying float particle_alpha;

void vertex() {
	vec4 clip = source_camera * MODEL_MATRIX * vec4(VERTEX, 1.0);
	vec2 span = field_rect.zw - field_rect.xy;
	vec2 middle = field_rect.xy + field_rect.zw - vec2(1.0);
	POSITION = vec4(clip.xy * vec2(span.x, -span.y) + clip.w * (middle + vec2(1.0) / target_size),
		clip.w - clip.z, clip.w);
	particle_alpha = INSTANCE_CUSTOM.x;
}

void fragment() {
	vec4 source = texture(spark_atlas, UV);
	vec2 pixel = (FRAGCOORD.xy - vec2(0.5)) / target_size;
	float alpha = source.a * particle_alpha;
	if (alpha < alpha_reference || any(lessThan(pixel, field_rect.xy)) || any(greaterThanEqual(pixel, field_rect.zw))) {
		discard;
	}
	vec3 encoded = clamp(source.rgb * gain * alpha, vec3(0.0), vec3(1.0));
	ALBEDO = OUTPUT_IS_SRGB ? encoded : mix(encoded / 12.92, pow((encoded + vec3(0.055)) / 1.055, vec3(2.4)),
		step(vec3(0.04045), encoded));
	ALPHA = 1.0;
}
