shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;

#include "res://act13_render_space.gdshaderinc"


uniform mat4 board_camera;
uniform mat4 source_world;
uniform mat3 source_normal_basis;
uniform vec4 crop;
uniform bool has_normal_map = false;
uniform sampler2D normal_map : repeat_enable, filter_linear_mipmap;

varying vec3 source_normal;
varying vec3 source_tangent;
varying vec3 source_bitangent;
varying float world_z;

void vertex() {
	vec4 world = source_world * vec4(VERTEX, 1.0);
	vec4 clip = board_camera * world;
	vec2 screen = clip.xy * vec2(0.5, -0.5) + 0.5 * clip.w;
	POSITION = vec4(2.0 * (screen - crop.xy * clip.w) / crop.zw - clip.w,
		act13_clip_z(clip, CLIP_SPACE_FAR), clip.w);
	world_z = world.z;
	source_normal = normalize(source_normal_basis * NORMAL);
	if (has_normal_map) {
		source_tangent = normalize(source_normal_basis * TANGENT);
		source_bitangent = normalize(source_normal_basis * -BINORMAL);
	}
}

void fragment() {
	vec3 n = normalize(source_normal);
	if (has_normal_map) {
		vec4 texel = texture(normal_map, UV);
		vec2 xy = vec2(2.0 * texel.g - 1.0, 1.0 - 2.0 * texel.r * texel.a);
		n = normalize(source_bitangent * xy.x + source_tangent * xy.y + n * sqrt(abs(1.0 - dot(xy, xy))));
	}
	n /= dot(abs(n), vec3(1.0));
	vec2 encoded = n.xy;
	if (n.z < 0.0) {
		encoded = (1.0 - abs(encoded.yx)) * (step(0.0, encoded) * 2.0 - 1.0);
	}
	// Two channels hold the octahedral normal. The third checks visibility against board depth.
	ALBEDO = act13_output_color(vec3(encoded * 0.5 + 0.5, (world_z + 8.0) / 24.0), OUTPUT_IS_SRGB);
}
