shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, blend_mix, depth_draw_never;

uniform mat4 source_clip;
uniform mat4 source_world;
uniform mat3 source_normal_basis;
uniform vec4 source_scissor;
uniform sampler2D base_layer : filter_linear, repeat_enable;
uniform sampler2D detail_layer : filter_linear, repeat_enable;
uniform sampler2D base_normal : filter_linear, repeat_enable;
uniform sampler2D detail_normal : filter_linear, repeat_enable;
uniform sampler2D reflection_weight : filter_linear, repeat_enable;
uniform samplerCube environment_map : filter_linear;
uniform vec3 eye;
uniform vec3 light_direction[4];
uniform vec3 light_color[4];
uniform vec3 ambient;
uniform vec3 grazing_color;
uniform float grazing_power = 4.0;
uniform float detail_intensity = 1.0;
uniform float alpha_scale = 1.0;
uniform float alpha_test = 0.0;
uniform bool mask_only;

varying vec4 tint;
varying vec3 source_position;
varying vec3 source_normal;
varying vec3 source_tangent;
varying vec3 source_bitangent;

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	vec2 pixel_offset = vec2(1.0 / 1280.0, 1.0 / 720.0) * clip.w;
	POSITION = vec4(vec2(clip.x, -clip.y) + pixel_offset, clip.w - clip.z, clip.w);
	tint = COLOR;
	source_position = (source_world * vec4(VERTEX, 1.0)).xyz;
	source_normal = normalize(source_normal_basis * NORMAL);
	source_tangent = normalize(source_normal_basis * TANGENT);
	source_bitangent = normalize(source_normal_basis * -BINORMAL);
}

vec2 read_normal(sampler2D image, vec2 uv) {
	vec4 encoded = texture(image, uv);
	return vec2(encoded.r * encoded.a, encoded.g);
}

vec3 srgb_to_linear(vec3 encoded) {
	return mix(encoded / 12.92, pow((encoded + vec3(0.055)) / 1.055, vec3(2.4)),
		step(vec3(0.04045), encoded));
}

void fragment() {
	vec2 pixel = FRAGCOORD.xy;
	if (any(lessThan(pixel, source_scissor.xy)) || any(greaterThanEqual(pixel, source_scissor.zw))) {
		discard;
	}
	float alpha = tint.a * alpha_scale;
	if (alpha < alpha_test) {
		discard;
	}
	ALPHA = alpha;
	if (mask_only) {
		ALBEDO = vec3(0.0);
	} else {
		vec4 diffuse = texture(base_layer, UV);
		vec3 detail = texture(detail_layer, UV2).rgb * detail_intensity;
		vec2 mapped = mix(read_normal(detail_normal, UV2), read_normal(base_normal, UV), diffuse.a) * 2.0 - 1.0;
		float vertical = sqrt(abs(1.0 - dot(mapped, mapped)));
		vec3 normal = normalize(source_tangent * mapped.x + source_bitangent * mapped.y + source_normal * vertical);
		vec3 light = ambient;
		for (int i = 0; i < 4; i++) {
			light += clamp(light_color[i] * dot(light_direction[i], normal), vec3(0.0), vec3(1.0));
		}
		vec3 eye_to_surface = normalize(source_position - eye);
		vec3 color = mix(detail, diffuse.rgb, diffuse.a) * tint.rgb * light;
		float grazing = pow(clamp(1.0 + dot(eye_to_surface, normal), 0.0, 1.0), grazing_power);
		vec3 reflected = texture(environment_map, reflect(eye_to_surface, normal)).rgb;
		vec3 contribution = mix(color, grazing_color, grazing) + texture(reflection_weight, UV).rgb * reflected;
		vec3 encoded = clamp(contribution, vec3(0.0), vec3(1.0));
		ALBEDO = OUTPUT_IS_SRGB ? encoded : srgb_to_linear(encoded);
	}
}
