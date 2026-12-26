shader_type spatial;
render_mode unshaded, blend_add, cull_back, shadows_disabled, fog_disabled, depth_draw_never;

uniform mat4 source_clip;
uniform sampler2D scene_depth : filter_nearest, repeat_disable;
uniform bool use_scene_depth = false;
uniform bool signed_ndc_depth = false;
uniform mat4 source_world;
uniform sampler2D trim_mask : filter_linear, repeat_enable;
uniform vec3 uv_rows[2];
uniform vec3 eye;
uniform vec3 off_color = vec3(0.0);
uniform vec3 on_color = vec3(0.0, 1.0, 1.0);
uniform vec2 distance_fade = vec2(0.01, -4.0);
uniform float alpha_scale = 1.0;
uniform float alpha_test = 0.00392156863;
uniform bool invert_mesh_v = false;
uniform bool test_intensity = false;

varying vec2 trim_uv;
varying vec4 tint;

void vertex() {
	vec4 vertex = vec4(VERTEX, 1.0);
	vec4 clip = source_clip * vertex;
	float depth_clip = clip.w - clip.z;
	if (use_scene_depth && signed_ndc_depth) {
		depth_clip = 2.0 * depth_clip - clip.w;
	}
	POSITION = vec4(clip.x, -clip.y, depth_clip, clip.w);
	vec3 uv = vec3(UV.x, invert_mesh_v ? 1.0 - UV.y : UV.y, 1.0);
	trim_uv = vec2(dot(uv, uv_rows[0]), 1.0 - dot(uv, uv_rows[1]));
	float distance = length(source_world * vertex - vec4(eye, 1.0));
	tint = COLOR;
	tint.a *= 1.0 - clamp(distance * distance_fade.x + distance_fade.y, 0.0, 1.0);
}

void fragment() {
	if (use_scene_depth) {
		vec3 encoded = texelFetch(scene_depth, 2 * ivec2(FRAGCOORD.xy), 0).rgb;
		float occluder = dot(round(encoded * 255.0), vec3(65536.0, 256.0, 1.0)) / 2147483648.0;
		// The original draw uses a 0.0001 Float24 polygon offset. The host's
		// constant bias is 1680 ULPs in the native half-range depth buffer.
		float depth_exponent = floor(log2(max(FRAGCOORD.z * 0.5, 1e-12)));
		float bias = 3360.0 * exp2(depth_exponent - 23.0);
		if (FRAGCOORD.z + bias < occluder) {
			discard;
		}
	}
	float intensity = texture(trim_mask, trim_uv).a;
	vec3 encoded = mix(off_color, on_color, intensity) * tint.rgb;
	float alpha = tint.a * alpha_scale;
	if (test_intensity) {
		alpha *= intensity;
		encoded = on_color * tint.rgb;
	}
	if (alpha < alpha_test) {
	  discard;
	}
	ALBEDO = OUTPUT_IS_SRGB ? encoded : mix(encoded / 12.92, pow((encoded + vec3(0.055)) / 1.055, vec3(2.4)), step(vec3(0.04045), encoded));
	ALPHA = alpha;
}
