shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, shadows_disabled, fog_disabled, depth_test_disabled, depth_draw_never;

uniform mat4 source_clip;
uniform mat4 source_world;
uniform vec4 eye;
uniform vec2 fade;
uniform vec3 uv_rows[2];
uniform vec3 light_color;
uniform float alpha_reference;
uniform bool halo;
uniform sampler2D atlas : filter_linear_mipmap, repeat_enable;

varying vec2 atlas_uv;
varying vec4 tint;

void vertex() {
	vec4 local = vec4(VERTEX, 1.0);
	vec4 clip = source_clip * local;
	POSITION = vec4(clip.xy * vec2(1.0, -1.0), clip.w - clip.z, clip.w);
	vec3 source_uv = vec3(UV, 1.0);
	atlas_uv = vec2(dot(uv_rows[0], source_uv), 1.0 - dot(uv_rows[1], source_uv));
	tint = halo ? COLOR : vec4(1.0);
	float distance_from_eye = length(source_world * local - eye);
	tint.a *= 1.0 - clamp(distance_from_eye * fade.y + fade.x, 0.0, 1.0);
}

void fragment() {
	if (texture(atlas, atlas_uv).a * tint.a < alpha_reference) {
		discard;
	}
	vec3 encoded = clamp(light_color * tint.rgb, vec3(0.0), vec3(1.0));
	ALBEDO = OUTPUT_IS_SRGB ? encoded : mix(encoded / 12.92, pow((encoded + vec3(0.055)) / 1.055, vec3(2.4)),
		step(vec3(0.04045), encoded));
	ALPHA = 1.0;
}
