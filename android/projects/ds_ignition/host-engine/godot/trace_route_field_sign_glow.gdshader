shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, depth_test_disabled, depth_draw_never;

uniform mat4 source_clip;
uniform mat4 source_world;
uniform vec4 eye;
uniform vec2 fade;
uniform vec3 uv_rows[2];
uniform vec2 gains;
uniform float alpha_reference;
uniform sampler2D stripe_atlas : filter_linear_mipmap, repeat_enable;
uniform sampler2D sign_atlas : filter_linear_mipmap, repeat_enable;

varying vec2 stripes;
varying vec4 tint;

void vertex() {
	vec4 point = vec4(VERTEX, 1.0);
	vec4 clip = source_clip * point;
	POSITION = vec4(clip.xy * vec2(1.0, -1.0), clip.w - clip.z, clip.w);
	vec3 uv = vec3(UV, 1.0);
	stripes = vec2(dot(uv_rows[0], uv), 1.0 - dot(uv_rows[1], uv));
	tint = COLOR;
	tint.a *= 1.0 - clamp(length(source_world * point - eye) * fade.y + fade.x, 0.0, 1.0);
}

void fragment() {
	vec4 sign = texture(sign_atlas, UV);
	if (sign.a * tint.a < alpha_reference) {
		discard;
	}
	vec3 rgb = clamp((sign.rgb * gains.x + texture(stripe_atlas, stripes).rgb * gains.y) * tint.rgb,
		vec3(0.0), vec3(1.0));
	ALBEDO = OUTPUT_IS_SRGB ? rgb : mix(rgb / 12.92, pow((rgb + vec3(0.055)) / vec3(1.055), vec3(2.4)),
		step(vec3(0.04045), rgb));
}
