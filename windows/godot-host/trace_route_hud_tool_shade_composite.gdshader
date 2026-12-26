shader_type canvas_item;
render_mode unshaded, blend_mix;

void fragment() {
	COLOR = vec4(0.0, 0.0, 0.0, texture(TEXTURE, UV).r);
}
