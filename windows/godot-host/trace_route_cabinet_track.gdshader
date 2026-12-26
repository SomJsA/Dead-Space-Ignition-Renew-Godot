shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform mat4 source_clip;
uniform vec4 scissor;
uniform vec3 uv_rows[2];
uniform sampler2D atlas : filter_linear_mipmap, repeat_enable;
uniform bool textured;
uniform vec3 base_tint;
uniform float gain;
uniform float alpha_reference;

varying vec2 scan_uv;
varying vec4 tint;

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	vec2 center = vec2(1.0 / 1280.0, 1.0 / 720.0) * clip.w;
	POSITION = vec4(vec2(clip.x, -clip.y) + center, clip.w - clip.z, clip.w);
	vec3 uv = vec3(UV.x, 1.0 - UV.y, 1.0);
	scan_uv = vec2(dot(uv_rows[0], uv), 1.0 - dot(uv_rows[1], uv));
	tint = COLOR;
}

void fragment() {
	if (any(lessThan(FRAGCOORD.xy, scissor.xy)) || any(greaterThanEqual(FRAGCOORD.xy, scissor.zw))) {
		discard;
	}
	vec4 pixel = textured ? texture(atlas, scan_uv) : vec4(base_tint, 1.0);
	if (textured && pixel.a * tint.a < alpha_reference) {
		discard;
	}
	vec3 rgb = clamp(pixel.rgb * tint.rgb * gain, vec3(0.0), vec3(1.0));
	ALBEDO = OUTPUT_IS_SRGB ? rgb : mix(rgb / 12.92, pow((rgb + vec3(0.055)) / 1.055, vec3(2.4)),
		step(vec3(0.04045), rgb));
}
