shader_type canvas_item;
render_mode unshaded, blend_disabled;

uniform sampler2D room_texture : filter_nearest, repeat_disable;
uniform sampler2D shade_texture : filter_nearest, repeat_disable;
uniform vec4 room_screen;
uniform vec4 shade_screen;
uniform vec4 room_uv;
uniform vec4 shade_uv;
uniform vec4 room_bounds;
uniform vec4 shade_bounds;
uniform vec4 room_tint;
uniform vec4 shade_tint;
varying vec2 screen_pixel;

void vertex() {
	screen_pixel = VERTEX;
}

vec2 image_coordinate(vec2 pixel, vec4 screen, vec4 uv, vec4 bounds) {
	vec2 t = (pixel - screen.xy) / (screen.zw - screen.xy);
	return clamp(mix(uv.xy, uv.zw, t), bounds.xy, bounds.zw);
}

float sample_inside(vec2 pixel, vec4 screen) {
	vec2 inside = step(screen.xy, pixel) * (vec2(1.0) - step(screen.zw, pixel));
	return inside.x * inside.y;
}

void fragment() {
	vec2 low_sample = screen_pixel - vec2(0.25);
	vec2 high_sample = screen_pixel + vec2(0.25);
	vec2 room_coverage = vec2(sample_inside(low_sample, room_screen), sample_inside(high_sample, room_screen));
	vec2 shade_coverage = vec2(sample_inside(low_sample, shade_screen), sample_inside(high_sample, shade_screen));
	if (room_coverage.x == room_coverage.y && shade_coverage.x == shade_coverage.y) {
		discard;
	}
	vec4 room = texture(room_texture, image_coordinate(screen_pixel, room_screen, room_uv, room_bounds)) * room_tint;
	vec4 shade = texture(shade_texture, image_coordinate(screen_pixel, shade_screen, shade_uv, shade_bounds)) * shade_tint;
	vec2 shade_alpha = shade_coverage * shade.a;
	vec2 room_alpha = room_coverage * room.a * (vec2(1.0) - shade_alpha);
	// Blend the two layers under each coverage mask before averaging the samples.
	vec3 first = room.rgb * room_alpha.x + shade.rgb * shade_alpha.x;
	vec3 second = room.rgb * room_alpha.y + shade.rgb * shade_alpha.y;
	COLOR = vec4((first + second) * 0.5, (room_alpha.x + room_alpha.y + shade_alpha.x + shade_alpha.y) * 0.5);
}
