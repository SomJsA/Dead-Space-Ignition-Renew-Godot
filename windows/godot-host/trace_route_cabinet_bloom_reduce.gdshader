shader_type canvas_item;
render_mode unshaded, blend_disabled;

uniform sampler2D glow_source : filter_nearest, repeat_disable;
const float WEIGHTS[5] = {1.0, 4.0, 6.0, 4.0, 1.0};

void fragment() {
	vec3 color = vec3(0.0);
	ivec2 extent = textureSize(glow_source, 0);
	// Each level has half the input dimensions. The original filter's
	// half-texel shift lands its center on this even source texel.
	ivec2 center = 2 * ivec2(UV * vec2(extent / 2));
	for (int y = 0; y < 5; y++) {
		for (int x = 0; x < 5; x++) {
			ivec2 sample_pos = clamp(center + ivec2(x - 2, y - 2), ivec2(0), extent - 1);
			color += texelFetch(glow_source, sample_pos, 0).rgb * WEIGHTS[x] * WEIGHTS[y];
		}
	}
	COLOR = vec4(color / 224.0, 1.0);
}
