shader_type canvas_item;
render_mode unshaded, blend_mix;

void fragment() {
	vec2 pane = vec2(UV.x * 0.5, UV.y);
	COLOR = vec4(texture(TEXTURE, pane).rgb, texture(TEXTURE, pane + vec2(0.5, 0.0)).r);
}
