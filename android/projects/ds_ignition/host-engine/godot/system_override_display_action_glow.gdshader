shader_type canvas_item;
render_mode unshaded, blend_add;

uniform vec3 glow_color;
uniform float glow_gain;
varying vec4 weights;

void vertex() {
	weights = COLOR;
}

void fragment() {
	COLOR = vec4(weights.rgb * glow_color, weights.a * glow_gain);
}
