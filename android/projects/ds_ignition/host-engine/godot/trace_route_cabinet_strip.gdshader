shader_type spatial;
render_mode unshaded, cull_back, shadows_disabled, fog_disabled, depth_draw_opaque;

uniform mat4 source_clip;
uniform mat4 source_world;
uniform mat3 source_normal_basis;
uniform vec4 scissor;
uniform vec3 uv_rows[10];
uniform vec3 eye;
uniform vec3 ambient;
uniform vec3 lights[4];
uniform vec3 light_colors[4];
uniform vec3 reflection_gain;
uniform float surface_gain;
uniform float alpha_reference;
uniform bool cutout;
uniform sampler2D atlas_wrap : filter_linear_mipmap, repeat_enable;
uniform sampler2D atlas_clamp : filter_linear_mipmap, repeat_disable;
uniform sampler2D surface_map : filter_linear, repeat_enable;
uniform sampler2D cutout_map : filter_linear, repeat_disable;
uniform samplerCube environment_map : filter_linear;

varying vec4 original_tint;
varying vec3 source_position;
varying vec3 source_normal;
varying vec4 atlas0;
varying vec4 atlas1;
varying vec2 detail_uv;
varying vec2 cutout_uv;

vec2 transformed(vec3 base, vec3 u, vec3 v) {
	return vec2(dot(base, u), 1.0 - dot(base, v));
}

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	POSITION = vec4(vec2(clip.x, -clip.y) + (vec2(1.0 / 1280.0, 1.0 / 720.0) * clip.w), clip.w - clip.z, clip.w);
	source_position = (source_world * vec4(VERTEX, 1.0)).xyz;
	source_normal = normalize(source_normal_basis * NORMAL);
	vec3 base = vec3(UV.x, 1.0 - UV.y, 1.0);
	atlas0 = vec4(transformed(base, uv_rows[0], uv_rows[1]), transformed(base, uv_rows[2], uv_rows[3]));
	atlas1 = vec4(transformed(base, uv_rows[4], uv_rows[5]), transformed(base, uv_rows[6], uv_rows[7]));
	detail_uv = UV;
	cutout_uv = transformed(vec3(UV2.x, 1.0 - UV2.y, 1.0), uv_rows[8], uv_rows[9]);
	original_tint = COLOR;
}

void fragment() {
	vec2 pixel = FRAGCOORD.xy;
	if (any(lessThan(pixel, scissor.xy)) || any(greaterThanEqual(pixel, scissor.zw))) {
		discard;
	}
	if (cutout && texture(cutout_map, cutout_uv).a * original_tint.a < alpha_reference) {
		discard;
	}
	vec4 layer0 = texture(atlas_wrap, atlas0.xy);
	vec4 layer1 = texture(atlas_clamp, atlas0.zw);
	vec4 layer2 = texture(atlas_clamp, atlas1.xy);
	vec4 layer3 = texture(atlas_clamp, atlas1.zw);
	vec3 layers = texture(surface_map, detail_uv).rgb * surface_gain;
	layers += layer0.rgb * layer0.a + layer1.rgb * layer1.a + layer2.rgb * layer2.a + layer3.rgb * layer3.a;
	vec3 lighting = ambient;
	vec3 normal = normalize(source_normal);
	for (int i = 0; i < 4; ++i) {
		lighting += clamp(dot(normal, lights[i]) * light_colors[i], vec3(0.0), vec3(1.0));
	}
	vec3 reflected = texture(environment_map, reflect(normalize(source_position - eye), normal)).rgb;
	vec3 encoded = clamp(layers * lighting * original_tint.rgb + reflected * reflection_gain, vec3(0.0), vec3(1.0));
	ALBEDO = OUTPUT_IS_SRGB ? encoded : mix(encoded / 12.92, pow((encoded + vec3(0.055)) / 1.055, vec3(2.4)),
		step(vec3(0.04045), encoded));
}
