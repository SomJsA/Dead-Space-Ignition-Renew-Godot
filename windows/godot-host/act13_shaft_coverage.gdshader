shader_type canvas_item;
render_mode unshaded, blend_add;

uniform sampler2D edge_planes : repeat_disable, filter_nearest;
varying vec2 fine_position;

void vertex() {
	fine_position = VERTEX * 0.5;
}

void fragment() {
	vec3 point = vec3(fine_position, 1.0);
	int polygon = int(UV.x);
	int plane_count = int(texelFetch(edge_planes, ivec2(0, polygon), 0).w);
	float cover_weight = texelFetch(edge_planes, ivec2(1, polygon), 0).w;
	float distance = 100000.0;
	for (int edge = 0; edge < plane_count; edge++) {
		vec3 plane = texelFetch(edge_planes, ivec2(edge, polygon), 0).xyz;
		distance = min(distance, dot(plane, point));
	}
	float face = step(0.0, distance);
	float coverage = clamp(distance + 0.5, 0.0, 1.0);
	COLOR.a *= mix(face, coverage, cover_weight);
}
