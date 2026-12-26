shader_type canvas_item;
render_mode unshaded, blend_mix;

void fragment() {
	vec2 sample_pos = vec2(UV.x * 0.5, UV.y);
	vec3 color = texture(TEXTURE, sample_pos).rgb;
	float coverage = texture(TEXTURE, sample_pos + vec2(0.5, 0.0)).r;
	COLOR = vec4(color, coverage);
}
