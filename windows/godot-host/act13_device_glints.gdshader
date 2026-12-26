shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, fog_disabled, shadows_disabled;

#include "res://act13_render_space.gdshaderinc"


uniform mat4 board_camera;

varying flat vec3 glint_color;
varying flat float role;
varying flat float attenuation;
varying flat float phase_offset;

void vertex() {
	vec4 clip = board_camera * MODEL_MATRIX * vec4(VERTEX, 1.0);
	POSITION = vec4(clip.x, -clip.y, act13_clip_z(clip, CLIP_SPACE_FAR), clip.w);
	glint_color = COLOR.rgb;
	role = INSTANCE_CUSTOM.x;
	attenuation = INSTANCE_CUSTOM.y;
	phase_offset = dot(MODEL_MATRIX[3].xy, vec2(0.33, 0.57));
}

float ring(float distance, float center, float width, float edge) {
	return 1.0 - smoothstep(width - edge, width + edge, abs(distance - center));
}

void fragment() {
	vec2 point = UV * 2.0 - 1.0;
	float radius = length(point);
	float edge = max(fwidth(radius) * 0.55, 0.018);
	float falloff = 1.0 - smoothstep(0.12, 1.0, radius);
	float core = 1.0 - smoothstep(0.045, 0.26 + edge, radius);
	float light = 0.0;
	float near_white = 0.0;

	if (role < 0.125) {
		float collar = ring(radius, 0.31, 0.042, edge);
		light = 0.26 * falloff * falloff + 0.43 * collar + 0.54 * core;
		near_white = core * 0.62;
	} else if (role < 0.375) {
		// The original particle feed remains separate. This compact glint marks the contact itself.
		float flash = 0.68 + 0.32 * sin(TIME * 32.0 + phase_offset);
		float streak = (1.0 - smoothstep(0.028, 0.14, abs(point.y)))
			* (1.0 - smoothstep(0.10, 0.81, abs(point.x)));
		float cross_streak = (1.0 - smoothstep(0.027, 0.12, abs(point.x + point.y)))
			* (1.0 - smoothstep(0.12, 0.56, radius));
		light = 0.26 * falloff * falloff + 0.49 * core + flash * (streak * 0.41 + cross_streak * 0.23);
		near_white = core * 0.38;
	} else if (role < 0.625) {
		float collar = ring(radius, 0.45, 0.042, edge);
		light = 0.20 * collar + 0.12 * core;
	} else {
		float collar = ring(radius, 0.37, 0.051, edge);
		float rim = ring(radius, 0.60, 0.046, edge);
		// Keep the receiver's textured aperture visible through the additive halo.
		float aperture = smoothstep(0.16, 0.40 + edge, radius);
		light = 0.39 * falloff * falloff * aperture + 0.57 * collar + 0.23 * rim;
	}
	ALBEDO = act13_output_color(mix(glint_color, vec3(1.0), near_white), OUTPUT_IS_SRGB);
	ALPHA = clamp(light, 0.0, 1.0) * (1.0 - attenuation);
}
