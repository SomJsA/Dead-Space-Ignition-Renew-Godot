shader_type canvas_item;

uniform vec4 atlas_bounds;
uniform float color_mix = 0.0;
uniform vec4 mix_luminance;
uniform mat4 quad_edges;

varying vec4 tile_tint;
varying vec2 board_position;

void vertex() {
	tile_tint = COLOR;
	board_position = VERTEX;
}

float inside_quad(vec2 point) {
	vec3 p = vec3(point, 1.0);
	float distance = min(min(dot(quad_edges[0].xyz, p), dot(quad_edges[1].xyz, p)),
		min(dot(quad_edges[2].xyz, p), dot(quad_edges[3].xyz, p)));
	return step(0.0, distance);
}

void fragment() {
	// The original two samples lie a quarter pixel along the diagonal.
	vec2 delta = vec2(0.25);
	float coverage = 0.5 * (inside_quad(board_position + delta) + inside_quad(board_position - delta));
	if (coverage == 0.0) {
		discard;
	}
	vec4 tinted = texture(TEXTURE, clamp(UV, atlas_bounds.xy, atlas_bounds.zw)) * tile_tint;
	float luma = dot(tinted.rgb, mix_luminance.rgb) + mix_luminance.a;
	COLOR = vec4(mix(tinted.rgb, vec3(luma), color_mix), tinted.a * coverage);
}
