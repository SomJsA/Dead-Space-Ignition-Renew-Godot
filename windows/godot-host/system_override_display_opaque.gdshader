shader_type spatial;
render_mode unshaded, cull_front, shadows_disabled, fog_disabled;

#include "res://system_override_display_space.gdshaderinc"

uniform mat4 original_camera_clip;
uniform bool zero_to_one_clip;
uniform sampler2D original_material : filter_linear_mipmap, repeat_enable;
uniform vec4 original_ambient;
uniform vec4 original_direction_a;
uniform vec4 original_direction_b;
uniform vec4 original_direction_c;
uniform vec4 original_light_a;
uniform vec4 original_light_b;
uniform vec4 original_light_c;
uniform bool transform_normal = false;
uniform mat3 original_normal_matrix;
varying vec3 surface_normal;

void vertex() {
	POSITION = display_position(original_camera_clip * vec4(VERTEX, 1.0), zero_to_one_clip);
	surface_normal = normalize(NORMAL);
	if (transform_normal) {
		surface_normal = normalize(original_normal_matrix * surface_normal);
	}
}

void fragment() {
	vec3 normal = transform_normal ? normalize(surface_normal) : surface_normal;
	vec3 lighting = original_ambient.rgb
		+ clamp(dot(normal, original_direction_a.xyz) * original_light_a.rgb, 0.0, 1.0)
		+ clamp(dot(normal, original_direction_b.xyz) * original_light_b.rgb, 0.0, 1.0)
		+ clamp(dot(normal, original_direction_c.xyz) * original_light_c.rgb, 0.0, 1.0);
	ALBEDO = display_color(texture(original_material, UV).rgb * lighting, OUTPUT_IS_SRGB);
}
