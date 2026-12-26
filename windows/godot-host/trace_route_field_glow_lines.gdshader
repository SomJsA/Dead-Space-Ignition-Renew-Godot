shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, depth_test_disabled, depth_draw_never;

uniform mat4 source_clip;
varying flat vec4 clipped_segment;
varying flat float segment_visible;
varying vec3 source_rgb;

vec2 screen_pixel(vec4 clip) {
	return (clip.xy / clip.w * vec2(0.5, -0.5) + vec2(0.5)) * vec2(640.0, 360.0);
}

// The guest line list uses aliased diamond coverage. The native viewport first
// clips each homogeneous endpoint before applying the pixel-center test.
bool clip_segment(vec4 start, vec4 end, out vec2 bounds) {
	vec4 start_distance = start.wwww + vec4(start.x, -start.x, start.y, -start.y);
	vec4 end_distance = end.wwww + vec4(end.x, -end.x, end.y, -end.y);
	bounds = vec2(0.0, 1.0);
	for (int i = 0; i < 4; i++) {
		float a = start_distance[i];
		float b = end_distance[i];
		if (a < 0.0 && b < 0.0) {
			return false;
		}
		if (a < 0.0) {
			bounds.x = max(bounds.x, a / (a - b));
		} else if (b < 0.0) {
			bounds.y = min(bounds.y, a / (a - b));
		}
	}
	return bounds.x < bounds.y;
}

bool exits_diamond(vec2 start, vec2 end, vec2 center) {
	vec2 a = start - center;
	vec2 step = end - start;
	vec2 diamond_origin = vec2(a.x + a.y, a.x - a.y);
	vec2 diamond_step = vec2(step.x + step.y, step.x - step.y);
	vec2 span = vec2(0.0, 2.0);
	for (int i = 0; i < 2; i++) {
		if (diamond_step[i] == 0.0) {
			if (abs(diamond_origin[i]) >= 0.5) {
				return false;
			}
		} else {
			float t0 = (-0.5 - diamond_origin[i]) / diamond_step[i];
			float t1 = (0.5 - diamond_origin[i]) / diamond_step[i];
			span.x = max(span.x, min(t0, t1));
			span.y = min(span.y, max(t0, t1));
		}
	}
	return span.y > span.x && span.y < 1.0;
}

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	vec4 other = source_clip * vec4(CUSTOM0.xyz, 1.0);
	vec4 start = CUSTOM0.w > 0.5 ? other : clip;
	vec4 end = CUSTOM0.w > 0.5 ? clip : other;
	vec2 bounds;
	segment_visible = 0.0;
	clipped_segment = vec4(0.0);
	if (clip_segment(start, end, bounds)) {
		vec4 first = mix(start, end, bounds.x);
		vec4 last = mix(start, end, bounds.y);
		if (first.w > 0.0 && last.w > 0.0) {
			clipped_segment = vec4(screen_pixel(first), screen_pixel(last));
			segment_visible = 1.0;
		}
	}
	POSITION = vec4(clip.x, -clip.y, clip.w - clip.z, clip.w);
	source_rgb = COLOR.rgb;
}

void fragment() {
	if (segment_visible < 0.5 || !exits_diamond(clipped_segment.xy, clipped_segment.zw, FRAGCOORD.xy)) {
		discard;
	}
	ALBEDO = OUTPUT_IS_SRGB ? source_rgb : mix(source_rgb / 12.92, pow((source_rgb + vec3(0.055)) / 1.055, vec3(2.4)),
		step(vec3(0.04045), source_rgb));
}
