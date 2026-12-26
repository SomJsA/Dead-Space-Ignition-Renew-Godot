shader_type canvas_item;
render_mode unshaded, blend_disabled;

uniform sampler2D previous_level : repeat_disable, filter_linear;

void fragment() {
	vec2 texel = 1.0 / vec2(textureSize(previous_level, 0));
	// Original half-resolution passes sample every other input texel center.
	vec2 coordinate = UV - 0.5 * texel;
	// Linear sampling pairs the ±1 and ±2 taps of [1, 4, 6, 4, 1].
	const float offsets[3] = float[3](-1.2, 0.0, 1.2);
	const float weights[3] = float[3](5.0, 6.0, 5.0);
	vec4 pixel = vec4(0.0);
	for (int y = 0; y < 3; ++y) {
		for (int x = 0; x < 3; ++x) {
			vec2 offset = vec2(offsets[x], offsets[y]) * texel;
			pixel += texture(previous_level, coordinate + offset) * weights[x] * weights[y];
		}
	}
	COLOR = pixel / 224.0;
}
