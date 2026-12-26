shader_type canvas_item;
render_mode unshaded, blend_mix;

uniform vec4 core_color;
uniform float core_strength;
uniform float alpha_reference;
varying vec4 native_color;
varying float native_depth;

void vertex() {
	native_color = COLOR;
	native_depth = CUSTOM0.x;
}

void fragment() {
	float coverage = native_color.a * core_color.a;
	if (coverage < alpha_reference || native_depth < 0.0 || native_depth > 1.0) {
		discard;
	}
	COLOR = vec4(native_color.rgb * core_color.rgb * core_strength, coverage);
}
