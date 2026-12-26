shader_type spatial;
render_mode unshaded, blend_add, cull_back, depth_test_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform mat4 source_clip;
uniform mat4 source_world;
uniform vec4 eye;
uniform vec2 distance_fade;
uniform vec3 uv_rows[2];
uniform sampler2D atlas : filter_linear_mipmap, repeat_enable;
uniform bool core;
uniform vec4 emitter_tint;
uniform float atlas_gain;
uniform float alpha_test;
uniform sampler2D scene_depth : filter_nearest, repeat_disable;
uniform bool use_scene_depth = false;
uniform bool signed_ndc_depth = false;

varying vec4 color_mod;
varying vec2 atlas_uv;

void vertex() {
	vec4 vertex = vec4(VERTEX, 1.0);
	vec4 clip = source_clip * vertex;
	float depth = clip.w - clip.z;
	if (use_scene_depth && signed_ndc_depth) {
		depth = 2.0 * depth - clip.w;
	}
	POSITION = vec4(clip.x, -clip.y, depth, clip.w);
	float distance = length(source_world * vertex - eye);
	color_mod = COLOR;
	color_mod.a *= 1.0 - clamp(distance * distance_fade.y + distance_fade.x, 0.0, 1.0);
	vec3 uv = vec3(UV, 1.0);
	atlas_uv = vec2(dot(uv_rows[0], uv), 1.0 - dot(uv_rows[1], uv));
}

void fragment() {
	if (use_scene_depth) {
		vec3 encoded = texelFetch(scene_depth, 2 * ivec2(FRAGCOORD.xy), 0).rgb;
		float occluder = dot(round(encoded * 255.0), vec3(65536.0, 256.0, 1.0)) / 2147483648.0;
		if (FRAGCOORD.z < occluder) {
			discard;
		}
	}
	vec3 rgb = color_mod.rgb * emitter_tint.yzw;
	float alpha = color_mod.a * emitter_tint.x;
	if (!core) {
		vec4 texel = textureLod(atlas, atlas_uv, 2.0);
		rgb = color_mod.rgb * mix(texel.rgb * atlas_gain, emitter_tint.rgb, emitter_tint.a);
		alpha = color_mod.a * texel.a;
	}
	if (alpha < alpha_test) {
		discard;
	}
	vec3 encoded = clamp(rgb * alpha, vec3(0.0), vec3(1.0));
	ALBEDO = OUTPUT_IS_SRGB ? encoded : mix(encoded / 12.92, pow((encoded + vec3(0.055)) / vec3(1.055), vec3(2.4)),
		step(vec3(0.04045), encoded));
	ALPHA = 1.0;
}
