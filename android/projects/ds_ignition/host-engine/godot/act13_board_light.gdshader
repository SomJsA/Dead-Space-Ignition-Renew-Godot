shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_test_disabled, depth_draw_never, cull_back, shadows_disabled, fog_disabled;

#include "res://act13_render_space.gdshaderinc"


uniform sampler2D board_depth : hint_depth_texture, repeat_disable, filter_nearest;
uniform mat4 board_camera;
uniform mat4 inverse_board_camera;
uniform vec3 eye;
uniform bool has_light_pcb = false;
uniform vec4 pcb_bounds;
uniform float pcb_height;
uniform vec2 pcb_uv_scale;
uniform vec2 pcb_uv_origin;
uniform mat3 pcb_normal_basis;
uniform sampler2D pcb_normal_map : repeat_enable, filter_linear_mipmap;
uniform sampler2D receiver_normals : filter_nearest, repeat_disable;
uniform vec4 receiver_normal_region;
uniform sampler2D rail_normals : filter_nearest, repeat_disable;
uniform vec4 rail_normal_region;

varying flat vec3 light_start;
varying flat vec3 light_axis;
varying flat float light_length;
varying flat float light_radius;
varying flat vec3 light_color;
varying flat float rail_light;

void vertex() {
	vec3 longitudinal = MODEL_MATRIX[1].xyz;
	float box_length = length(longitudinal);
	light_axis = longitudinal / box_length;
	light_radius = length(MODEL_MATRIX[0].xyz) * 0.5;
	light_length = max(0.0, box_length - light_radius * 2.0);
	light_start = MODEL_MATRIX[3].xyz - light_axis * light_length * 0.5;
	light_color = COLOR.rgb;
	rail_light = INSTANCE_CUSTOM.x;
	vec4 clip = board_camera * MODEL_MATRIX * vec4(VERTEX, 1.0);
	POSITION = vec4(clip.x, -clip.y, act13_clip_z(clip, CLIP_SPACE_FAR), clip.w);
}


uniform float shaft_radius;

bool belongs_to_shaft(vec3 point) {
	vec3 delta = point - light_start;
	float along = dot(delta, light_axis);
	vec3 radial = delta - light_axis * along;
	return along >= -shaft_radius && along <= light_length + shaft_radius
		&& dot(radial, radial) <= shaft_radius * shaft_radius * 1.30;
}

vec3 recover_shaft_neighbor(vec3 tangent, vec2 texel, float lane, vec3 position, vec2 uv) {
	if (abs(tangent.z) < 0.18 || !belongs_to_shaft(position + lane * tangent)) {
		return tangent;
	}
	vec2 coordinate = uv - lane * texel;
	float sample_depth = textureLod(board_depth, coordinate, 0.0).r;
	if (sample_depth == 0.0) {
		return tangent;
	}
	vec2 xy = coordinate * vec2(2.0, -2.0) + vec2(-1.0, 1.0);
	vec4 reconstructed = inverse_board_camera * vec4(xy, 1.0 - sample_depth, 1.0);
	vec3 adjacent = reconstructed.xyz / reconstructed.w;
	vec3 corrected = lane * (position - adjacent);
	if (abs(corrected.z) > 0.18 || belongs_to_shaft(adjacent)) {
		return tangent;
	}
	return corrected;
}

vec3 surface_normal(sampler2D normal_texture, vec4 region, vec2 uv, float depth_z, vec3 fallback) {
	if (region.z <= 0.0) {
		return fallback;
	}
	vec2 coord = (uv - region.xy) / region.zw;
	if (any(lessThan(coord, vec2(0.0))) || any(greaterThanEqual(coord, vec2(1.0)))) {
		return fallback;
	}
	vec4 packed = texture(normal_texture, coord);
	if (packed.a <= 0.99 || abs(packed.b * 24.0 - 8.0 - depth_z) >= 0.19) {
		return fallback;
	}
	vec2 oct = 2.0 * packed.rg - 1.0;
	vec3 normal = vec3(oct, 1.0 - abs(oct.x) - abs(oct.y));
	normal.xy -= (step(0.0, normal.xy) * 2.0 - 1.0) * max(0.0, -normal.z);
	return normal;
}

void fragment() {
	float depth = texture(board_depth, SCREEN_UV).r;
	// Convert the normalized reverse-Z depth sample back to the source camera's clip space.
	vec2 clip_xy = SCREEN_UV * vec2(2.0, -2.0) + vec2(-1.0, 1.0);
	vec4 world_at_pixel = inverse_board_camera * vec4(clip_xy, 1.0 - depth, 1.0);
	vec3 position = world_at_pixel.xyz / world_at_pixel.w;
	// Recover opaque surface normals from the same depth sample used for position.
	vec3 horizontal = dFdx(position);
	vec3 vertical = dFdy(position);
	bool use_pcb = depth == 0.0;
	if (use_pcb) {
		if (!has_light_pcb) {
			discard;
		}
		// The translucent PCB has a surface in the original light pass and no opaque depth.
		vec4 clip_depth_axis = inverse_board_camera[2];
		float plane_slope = clip_depth_axis.z - pcb_height * clip_depth_axis.w;
		if (abs(plane_slope) < 1e-8) {
			discard;
		}
		float clip_step = (pcb_height * world_at_pixel.w - world_at_pixel.z) / plane_slope;
		vec4 plane_hit = world_at_pixel + clip_depth_axis * clip_step;
		if (plane_hit.w <= 0.0 || clip_step < -1.0 || clip_step > 0.0) {
			discard;
		}
		position = plane_hit.xyz / plane_hit.w;
		if (any(lessThan(position.xy, pcb_bounds.xy)) || any(greaterThan(position.xy, pcb_bounds.zw))) {
			discard;
		}
	}
	vec3 view = eye - position;
	float along = clamp(dot(position - light_start, light_axis), 0.0, light_length);
	vec3 light = light_start + light_axis * along - position;
	float attenuation = 1.0 - length(light) / light_radius;
	if (attenuation <= 0.0) {
		discard;
	}
	if (!use_pcb && light_length > 1.0 && (abs(horizontal.z) >= 0.18 || abs(vertical.z) >= 0.18)
			&& !belongs_to_shaft(position)) {
		vec2 texel = 1.0 / vec2(textureSize(board_depth, 0));
		vec2 lane = vec2(1.0) - 2.0 * mod(floor(FRAGCOORD.xy), vec2(2.0));
		horizontal = recover_shaft_neighbor(horizontal, vec2(texel.x, 0.0), lane.x, position, SCREEN_UV);
		vertical = recover_shaft_neighbor(vertical, vec2(0.0, texel.y), lane.y, position, SCREEN_UV);
	}
	vec3 normal;
	if (use_pcb) {
		vec4 packed_normal = textureLod(pcb_normal_map, position.xy * pcb_uv_scale + pcb_uv_origin, 0.0);
		vec2 xy = vec2(2.0 * packed_normal.g - 1.0, 1.0 - 2.0 * packed_normal.r * packed_normal.a);
		normal = pcb_normal_basis * vec3(xy, sqrt(abs(1.0 - dot(xy, xy))));
	} else {
		normal = cross(horizontal, vertical);
		if (rail_light > 0.5) {
			normal = surface_normal(rail_normals, rail_normal_region, SCREEN_UV, position.z, normal);
		} else if (light_length < 0.05) {
			normal = surface_normal(receiver_normals, receiver_normal_region, SCREEN_UV, position.z, normal);
		}
	}
	normal *= inversesqrt(max(dot(normal, normal), 1e-12));
	if (dot(normal, view) < 0.0) {
		normal = -normal;
	}
	float diffuse = clamp(dot(normal, light), 0.0, 1.0);
	float specular = pow(clamp(dot(normal, normalize(light + view)), 0.0, 1.0), 80.0);
	float amount = min(1.0, (diffuse + specular) * 0.5) * attenuation;
	ALBEDO = act13_output_color(light_color * amount, OUTPUT_IS_SRGB);
	// Add light to the board color while preserving the opacity used for the backdrop.
	ALPHA = 0.0;
}
