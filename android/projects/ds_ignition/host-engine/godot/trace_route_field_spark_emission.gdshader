shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, shadows_disabled, fog_disabled, depth_test_disabled, depth_draw_never;

uniform mat4 source_camera;
uniform sampler2D spark_atlas : filter_linear_mipmap, repeat_enable;
uniform vec3 native_eye;
uniform vec2 distance_fade;
uniform float alpha_reference;
varying float effective_opacity;

void vertex() {
	vec4 world = MODEL_MATRIX * vec4(VERTEX, 1.0);
	vec4 clip = source_camera * world;
	POSITION = vec4(clip.x, -clip.y, clip.w - clip.z, clip.w);
	float dist = length(world - vec4(native_eye, 1.0));
	effective_opacity = INSTANCE_CUSTOM.x * (1.0 - clamp(dist * distance_fade.x + distance_fade.y, 0.0, 1.0));
}

void fragment() {
	vec4 texel = texture(spark_atlas, UV);
	if (texel.a * effective_opacity < alpha_reference) {
		discard;
	}
	vec3 rgb = texel.rgb;
	ALBEDO = OUTPUT_IS_SRGB ? rgb : mix(rgb / 12.92, pow((rgb + vec3(0.055)) / 1.055, vec3(2.4)),
		step(vec3(0.04045), rgb));
	ALPHA = 1.0;
}
