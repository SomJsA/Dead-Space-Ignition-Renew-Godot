shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, shadows_disabled, fog_disabled, depth_test_disabled, depth_draw_never;

uniform mat4 source_clip;
uniform float atlas_pane;
uniform sampler2D terrain_atlas : filter_linear, repeat_enable;
uniform vec3 uv_rows[2];
uniform float color_gain = 1.0;
uniform float alpha_scale = 1.0;
uniform float alpha_reference = 0.0;
varying vec4 tint;
varying vec2 atlas_uv;

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	POSITION = vec4(clip.x * 0.5 + clip.w * (atlas_pane - 0.5 + 1.0 / 1600.0),
		-clip.y + clip.w / 518.0, clip.w - clip.z, clip.w);
	vec3 uv = vec3(UV, 1.0);
	atlas_uv = vec2(dot(uv_rows[0], uv), 1.0 - dot(uv_rows[1], uv));
	tint = COLOR;
}

void fragment() {
	float pane_x = FRAGCOORD.x - 800.0 * atlas_pane;
	vec4 texel = texture(terrain_atlas, atlas_uv);
	float alpha = texel.a * tint.a * alpha_scale;
	if (alpha < alpha_reference || pane_x < 0.0 || pane_x >= 800.0) {
		discard;
	}
	vec3 encoded = clamp(texel.rgb * tint.rgb * (color_gain * alpha), vec3(0.0), vec3(1.0));
	ALBEDO = OUTPUT_IS_SRGB ? encoded : mix(encoded / 12.92, pow((encoded + vec3(0.055)) / 1.055, vec3(2.4)),
		step(vec3(0.04045), encoded));
	ALPHA = 1.0;
}
