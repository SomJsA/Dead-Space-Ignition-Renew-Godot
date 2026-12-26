shader_type spatial;
render_mode unshaded, cull_back, shadows_disabled, fog_disabled, depth_draw_opaque;

uniform mat4 source_clip;
uniform mat4 source_world;
uniform mat3 source_normal_basis;
uniform vec3 eye;
uniform vec3 ambient;
uniform vec3 light_dirs[4];
uniform vec3 light_colors[4];
uniform vec3 tint_scale;
uniform vec3 reflection_scale;
uniform samplerCube environment_map : filter_linear;

varying vec3 source_position;
varying vec3 source_normal;
varying vec3 paint;

void vertex() {
	vec4 local = vec4(VERTEX, 1.0);
	vec4 clip = source_clip * local;
	POSITION = vec4(clip.xy * vec2(1.0, -1.0) + vec2(1.0 / 1280.0, 1.0 / 720.0) * clip.w,
		clip.w - clip.z, clip.w);
	source_position = (source_world * local).xyz;
	source_normal = normalize(source_normal_basis * NORMAL);
	paint = COLOR.rgb;
}

void fragment() {
	vec3 normal = normalize(source_normal);
	vec3 lighting = ambient;
	for (int i = 0; i < 4; ++i) {
		lighting += clamp(dot(normal, light_dirs[i]) * light_colors[i], vec3(0.0), vec3(1.0));
	}
	vec3 view = normalize(source_position - eye);
	vec3 rgb = clamp(paint * tint_scale * lighting +
		texture(environment_map, reflect(view, normal)).rgb * reflection_scale, vec3(0.0), vec3(1.0));
	ALBEDO = OUTPUT_IS_SRGB ? rgb : mix(rgb / 12.92, pow((rgb + vec3(0.055)) / vec3(1.055), vec3(2.4)),
		step(vec3(0.04045), rgb));
}
