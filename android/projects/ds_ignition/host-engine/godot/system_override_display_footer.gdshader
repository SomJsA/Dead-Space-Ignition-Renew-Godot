shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

#include "res://system_override_display_space.gdshaderinc"

uniform mat4 original_camera_clip;
varying vec2 surface_uv;
uniform bool zero_to_one_clip = false;
uniform sampler2D original_material : filter_linear_mipmap, repeat_enable;
uniform float fragment_gain;
uniform sampler2D active_segments : filter_nearest, repeat_disable;
uniform bool use_active_segments = true;
uniform float original_opacity = 1.0;
varying vec2 segment;

void vertex() {
	vec4 clip = original_camera_clip * vec4(VERTEX, 1.0);
	POSITION = display_position(clip, zero_to_one_clip);
	segment = UV2;
	surface_uv = UV;
}

void fragment() {
	if (use_active_segments && texture(active_segments, segment).r < 0.5) {
		discard;
	}
	vec4 source = texture(original_material, surface_uv);
	ALBEDO = display_color(source.rgb * fragment_gain, OUTPUT_IS_SRGB);
	ALPHA = original_opacity;
}
