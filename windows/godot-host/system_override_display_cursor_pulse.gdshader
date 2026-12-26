shader_type canvas_item;
render_mode unshaded, blend_mix;

uniform sampler2D pulse_atlas : repeat_enable, filter_linear_mipmap;
uniform float source_gain;
uniform float alpha_reference;

void fragment() {
	vec4 source = texture(pulse_atlas, UV);
	float alpha = source.a * COLOR.a;
	if (alpha < alpha_reference) {
		discard;
	}
	COLOR = vec4(source.rgb * COLOR.rgb * source_gain, alpha);
}
