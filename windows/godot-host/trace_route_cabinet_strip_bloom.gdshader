shader_type spatial;
render_mode unshaded, blend_add, cull_back, depth_test_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform mat4 source_clip;
uniform mat4 source_world;
uniform vec4 eye;
uniform vec2 distance_fade;
uniform vec3 uv_rows[10];
uniform vec3 off_color;
uniform vec3 on_color;
uniform float color_mix;
uniform float opacity;
uniform bool cutout;
uniform float alpha_test;
uniform sampler2D atlas_wrap : filter_linear_mipmap, repeat_enable;
uniform sampler2D atlas_clamp : filter_linear_mipmap, repeat_disable;
uniform sampler2D cutout_map : filter_linear, repeat_disable;
uniform sampler2D scene_depth : filter_nearest, repeat_disable;
uniform bool use_scene_depth = false;
uniform bool signed_ndc_depth = false;

varying vec4 color_mod;
varying vec4 atlas0;
varying vec4 atlas1;
varying vec2 cut_uv;

vec2 transformed(vec3 uv, vec3 u, vec3 v) {
	return vec2(dot(uv, u), 1.0 - dot(uv, v));
}

void vertex() {
	vec4 v = vec4(VERTEX, 1.0);
	vec4 p = source_clip * v;
	float depth = p.w - p.z;
	if (use_scene_depth && signed_ndc_depth) {
		depth = 2.0 * depth - p.w;
	}
	POSITION = vec4(p.x, -p.y, depth, p.w);
	vec3 base = vec3(UV.x, 1.0 - UV.y, 1.0);
	atlas0 = vec4(transformed(base, uv_rows[0], uv_rows[1]), transformed(base, uv_rows[2], uv_rows[3]));
	atlas1 = vec4(transformed(base, uv_rows[4], uv_rows[5]), transformed(base, uv_rows[6], uv_rows[7]));
	cut_uv = transformed(vec3(UV2.x, 1.0 - UV2.y, 1.0), uv_rows[8], uv_rows[9]);
	color_mod = COLOR;
	color_mod.a *= 1.0 - clamp(length(source_world * v - eye) * distance_fade.y + distance_fade.x, 0.0, 1.0);
}

void fragment() {
	if (use_scene_depth) {
		vec3 encoded = texelFetch(scene_depth, 2 * ivec2(FRAGCOORD.xy), 0).rgb;
		float occluder = dot(round(encoded * 255.0), vec3(65536.0, 256.0, 1.0)) / 2147483648.0;
		if (FRAGCOORD.z < occluder) {
			discard;
		}
	}
	vec4 a = textureLod(atlas_wrap, atlas0.xy, 0.0);
	vec4 b = textureLod(atlas_clamp, atlas0.zw, 0.0);
	vec4 c = textureLod(atlas_clamp, atlas1.xy, 0.0);
	vec4 d = textureLod(atlas_clamp, atlas1.zw, 0.0);
	vec3 color = mix(off_color, d.rgb, d.a);
	color = mix(color, c.rgb, c.a);
	color = mix(color, b.rgb, b.a);
	color = mix(color, a.rgb, a.a);
	color = mix(color, on_color, color_mix) * color_mod.rgb;
	float alpha = color_mod.a * (cutout ? texture(cutout_map, cut_uv).a : opacity);
	if (alpha < alpha_test) {
		discard;
	}
	vec3 rgb = clamp(color * alpha, vec3(0.0), vec3(1.0));
	ALBEDO = OUTPUT_IS_SRGB ? rgb : mix(rgb / 12.92,pow((rgb + vec3(0.055)) / vec3(1.055), vec3(2.4)),
		step(vec3(0.04045), rgb));
	ALPHA = 1.0;
}
