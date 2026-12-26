shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, depth_draw_opaque;

uniform mat4 source_clip;
uniform mat4 source_world;
uniform mat3 normal_basis;
uniform vec3 eye;
uniform vec3 ambient;
uniform vec3 light_dirs[4];
uniform vec3 light_colors[4];
uniform float normal_mix;
uniform vec2 detail_mix;
uniform vec2 grazing_response;
uniform vec4 grazing_color;
uniform vec3 reflection_weight;
uniform sampler2D rail_atlas : filter_linear_mipmap, repeat_enable;
uniform sampler2D rail_normal : filter_linear_mipmap, repeat_enable;
uniform sampler2D detail_atlas : filter_linear_mipmap, repeat_enable;
uniform sampler2D detail_normal : filter_linear_mipmap, repeat_enable;
uniform samplerCube environment_low : filter_linear;
uniform samplerCube environment_detail : filter_linear;

varying vec3 world_position;
varying vec3 normal_dir;
varying vec3 tangent_dir;
varying vec3 binormal_dir;

void vertex() {
	vec4 point = vec4(VERTEX, 1.0);
	vec4 clip = source_clip * point;
	POSITION = vec4(clip.xy * vec2(1.0, -1.0) + vec2(1.0 / 1280.0, 1.0 / 720.0) * clip.w,
		clip.w - clip.z, clip.w);
	world_position = (source_world * point).xyz;
	normal_dir = normalize(normal_basis * NORMAL);
	tangent_dir = normalize(normal_basis * TANGENT);
	binormal_dir = normalize(normal_basis * BINORMAL);
}

void fragment() {
	if (FRAGCOORD.y >= 368.0) {
		discard;
	}
	vec4 rail = texture(rail_atlas, UV);
	vec4 primary = texture(rail_normal, UV);
	vec4 detail = texture(detail_normal, UV2);
	vec2 detail_xy = vec2(detail.r * detail.a, detail.g);
	vec2 primary_xy = vec2(primary.r * primary.a, primary.g);
	vec2 xy = mix(detail_xy, primary_xy, rail.a) * 2.0 - 1.0;
	xy.x *= mix(normal_mix, 1.0, rail.a);
	float z = sqrt(abs(1.0 - dot(xy, xy)));
	vec3 normal = normalize(tangent_dir * xy.x + binormal_dir * xy.y + normal_dir * z);
	vec3 incoming = normalize(world_position - eye);
	vec3 reflected = reflect(incoming, normal);
	vec3 secondary = texture(detail_atlas, UV2).rgb * detail_mix.x +
		texture(environment_detail, reflected).rgb * detail_mix.y;
	vec3 base = mix(secondary, rail.rgb, rail.a);
	vec3 lighting = ambient;
	for (int i = 0; i < 4; ++i) {
		lighting += clamp(dot(normal, light_dirs[i]) * light_colors[i], vec3(0.0), vec3(1.0));
	}
	float grazing = clamp(pow(clamp(1.0 + dot(incoming, normal), 0.0, 1.0), grazing_response.x) *
		grazing_color.a + grazing_response.y, 0.0, 1.0);
	vec3 rgb = mix(base * lighting, grazing_color.rgb, grazing) +
		texture(environment_low, reflected).rgb * reflection_weight;
	rgb = clamp(rgb, vec3(0.0), vec3(1.0));
	ALBEDO = OUTPUT_IS_SRGB ? rgb : mix(rgb / 12.92, pow((rgb + vec3(0.055)) / vec3(1.055), vec3(2.4)),
		step(vec3(0.04045), rgb));
}
