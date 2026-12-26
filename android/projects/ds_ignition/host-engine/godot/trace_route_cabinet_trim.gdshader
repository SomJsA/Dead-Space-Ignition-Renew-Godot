shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, depth_draw_never;

uniform mat4 source_clip;
uniform mat4 source_world;
uniform mat3 source_normal_basis;
uniform vec4 source_scissor;
uniform sampler2D trim_mask : filter_linear, repeat_enable;
uniform samplerCube trim_reflection : filter_linear;
uniform vec3 uv_rows[2];
uniform vec3 eye;
uniform vec3 ambient;
uniform vec3 light_direction[4];
uniform vec3 light_color[4];
uniform vec3 unlit_color;
uniform vec3 lit_color;
uniform vec3 reflection_weight;
uniform float alpha_scale = 1.0;

varying vec3 source_position;
varying vec3 source_normal;
varying vec2 trim_uv;
varying vec4 tint;

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	vec2 pixel_center = vec2(1.0 / 1280.0, 1.0 / 720.0) * clip.w;
	POSITION = vec4(vec2(clip.x, -clip.y) + pixel_center, clip.w - clip.z, clip.w);
	source_position = (source_world * vec4(VERTEX, 1.0)).xyz;
	source_normal = normalize(source_normal_basis * NORMAL);
	vec3 uv = vec3(UV, 1.0);
	trim_uv = vec2(dot(uv, uv_rows[0]), 1.0 - dot(uv, uv_rows[1]));
	tint = COLOR;
}

void fragment() {
	vec2 pixel = FRAGCOORD.xy;
	if (any(lessThan(pixel, source_scissor.xy)) || any(greaterThanEqual(pixel, source_scissor.zw))) {
		discard;
	}
	vec3 lighting = ambient;
	float length_squared = dot(source_normal, source_normal);
	for (int i = 0; i < 4; i++) {
		lighting += clamp(dot(source_normal, light_direction[i]) * length_squared * light_color[i], vec3(0.0), vec3(1.0));
	}
	vec3 diffuse = mix(unlit_color, lit_color, texture(trim_mask, trim_uv).a) * tint.rgb * lighting;
	vec3 reflection = texture(trim_reflection, reflect(normalize(source_position - eye), normalize(source_normal))).rgb;
	vec3 encoded = clamp(diffuse + reflection * reflection_weight, vec3(0.0), vec3(1.0));
	ALBEDO = OUTPUT_IS_SRGB ? encoded : mix(encoded / 12.92, pow((encoded + vec3(0.055)) / 1.055, vec3(2.4)),
		step(vec3(0.04045), encoded));
	ALPHA = tint.a * alpha_scale;
}
