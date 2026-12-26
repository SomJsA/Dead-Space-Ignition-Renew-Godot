shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, depth_test_disabled, depth_draw_never;

uniform mat4 source_clip;
uniform mat4 source_world;
uniform vec3 uv_rows[2];
uniform vec3 source_eye;
uniform vec3 distance_parameters;
uniform float opacity;
uniform float strength;
uniform float alpha_reference;
uniform bool opacity_pass;
uniform float pane_width = 640.0;
uniform sampler2D refraction_atlas : filter_linear, repeat_enable;

varying vec2 atlas_uv;
varying vec3 world_position;
varying vec4 tint;

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	float crop = 320.0 / pane_width;
	POSITION = vec4(clip.x * crop + (crop - (opacity_pass ? 0.0 : 1.0)) * clip.w, -clip.y, clip.w - clip.z, clip.w);
	vec3 uv = vec3(UV, 1.0);
	atlas_uv = vec2(dot(uv, uv_rows[0]), 1.0 - dot(uv, uv_rows[1]));
	world_position = (source_world * vec4(VERTEX, 1.0)).xyz;
	tint = COLOR;
}

void fragment() {
	float local_x = FRAGCOORD.x - (opacity_pass ? pane_width : 0.0);
	float alpha = clamp(tint.a * opacity, 0.0, 1.0);
	if (local_x < 0.0 || local_x >= pane_width || alpha < alpha_reference) {
		discard;
	}
	float fade = clamp(distance_parameters.y - distance(world_position, source_eye) * distance_parameters.x, 0.0, 1.0) + distance_parameters.z;
	vec2 refracted = tint.rg * texture(refraction_atlas, atlas_uv).rg;
	// Store the contribution and blend weights separately so filtering the guide
	// also preserves coverage at the edge of the effect.
	vec3 encoded = opacity_pass ? vec3(alpha * alpha, alpha, 0.0) : strength * alpha * vec3(refracted, alpha * fade);
	ALBEDO = OUTPUT_IS_SRGB ? encoded : mix(encoded / 12.92, pow((encoded + vec3(0.055)) / 1.055, vec3(2.4)),
		step(vec3(0.04045), encoded));
}
