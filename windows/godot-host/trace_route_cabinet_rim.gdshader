shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, depth_draw_opaque;

uniform mat4 source_clip;
uniform vec2 source_y;
uniform mat4 source_world;
uniform mat3 source_normal_basis;
uniform sampler2D albedo_atlas : filter_linear_mipmap, repeat_enable;
uniform sampler2D normal_atlas : filter_linear_mipmap, repeat_enable;
uniform samplerCube environment_low : filter_linear;
uniform samplerCube environment_detail : filter_linear;
uniform vec3 eye;
uniform vec3 ambient;
uniform vec3 light_dirs[4];
uniform vec3 light_colors[4];
uniform vec2 angle_response;
uniform vec2 texture_weight;
uniform vec4 base_mix;
uniform vec4 grazing_mix;
uniform vec3 environment_weight;

varying vec3 source_position;
varying vec3 source_normal;
varying vec3 source_tangent;
varying vec3 source_binormal;
varying vec4 tint;

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	POSITION = vec4(vec2(clip.x, -clip.y) + vec2(1.0 / 1280.0, 1.0 / 720.0) * clip.w, clip.w - clip.z, clip.w);
	source_position = (source_world * vec4(VERTEX, 1.0)).xyz;
	source_normal = normalize(source_normal_basis * NORMAL);
	source_tangent = normalize(source_normal_basis * TANGENT);
	source_binormal = normalize(source_normal_basis * cross(TANGENT, NORMAL)) * CUSTOM0.x;
	tint = COLOR;
}

void fragment() {
	if (FRAGCOORD.y < source_y.x || FRAGCOORD.y >= source_y.y) {
		discard;
	}
	vec4 packed_normal = texture(normal_atlas, UV);
	vec2 map_normal = vec2(1.0 - 2.0 * packed_normal.r * packed_normal.a, 2.0 * packed_normal.g - 1.0);
	float z = sqrt(abs(1.0 - dot(map_normal, map_normal)));
	vec3 normal = normalize(source_tangent * map_normal.x + source_binormal * map_normal.y + source_normal * z);
	vec3 seen = normalize(source_position - eye);
	vec3 reflected = reflect(seen, normal);
	vec3 base = texture(albedo_atlas, UV).rgb * texture_weight.x +
		texture(environment_detail, reflected).rgb * texture_weight.y;
	base = mix(base, base_mix.rgb, base_mix.a);
	vec3 light = ambient;
	for (int i = 0; i < 4; i++) {
		light += clamp(dot(normal, light_dirs[i]) * light_colors[i], vec3(0.0), vec3(1.0));
	}
	float grazing = clamp(pow(clamp(1.0 + dot(seen, normal), 0.0, 1.0), angle_response.x) *
		grazing_mix.a + angle_response.y, 0.0, 1.0);
	vec3 color = mix(base * tint.rgb * light, grazing_mix.rgb, grazing) +
		texture(environment_low, reflected).rgb * environment_weight;
	color = clamp(color, vec3(0.0), vec3(1.0));
	ALBEDO = OUTPUT_IS_SRGB ? color : mix(color / 12.92, pow((color + vec3(0.055)) / 1.055, vec3(2.4)),
		step(vec3(0.04045), color));
}
