shader_type canvas_item;
render_mode unshaded, blend_disabled;

const float kernel[5] = {1.0, 4.0, 6.0, 4.0, 1.0};

void fragment() {
	vec4 filtered = vec4(0.0);
	for (int y = 0; y < 5; y++) {
		for (int x = 0; x < 5; x++) {
			vec2 sample_uv = UV + (vec2(float(x), float(y)) - 2.5) * TEXTURE_PIXEL_SIZE;
			filtered += texture(TEXTURE, sample_uv) * kernel[x] * kernel[y];
		}
	}
	COLOR = filtered / 224.0;
}
