shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, depth_test_disabled, depth_draw_never;

uniform mat4 source_clip;
uniform vec3 ambient;
uniform vec3 light_direction[4];
uniform vec3 light_color[4];
uniform vec3 base_color;
uniform vec3 emission_color;
uniform float color_gain = 1.0;
varying vec3 normal_local;
varying vec3 tint;

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	POSITION = vec4(clip.x + clip.w / 1280.0, -clip.y + clip.w / 720.0, clip.w - clip.z, clip.w);
	normal_local = normalize(NORMAL);
	tint = COLOR.rgb;
}

void fragment() {
	vec3 normal = normalize(normal_local);
	vec3 lighting = ambient;
	for (int index = 0; index < 4; index++) {
		lighting += clamp(dot(normal, light_direction[index]) * light_color[index], vec3(0.0), vec3(1.0));
	}
	vec3 encoded = clamp(tint * base_color * lighting + emission_color * color_gain, vec3(0.0), vec3(1.0));
	ALBEDO = OUTPUT_IS_SRGB ? encoded : mix(encoded / 12.92, pow((encoded + vec3(0.055)) / 1.055, vec3(2.4)),
		step(vec3(0.04045), encoded));
}
