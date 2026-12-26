shader_type canvas_item;
render_mode unshaded, blend_disabled;

uniform sampler2D field_atlas : filter_linear_mipmap, repeat_enable;
uniform vec2 field_base;
uniform float field_mix;
uniform float sample_gain;
uniform float red_green_gain;
uniform float alpha_gain;
uniform float alpha_ref;
uniform vec3 center;
uniform vec3 falloff;
varying vec4 original_position;
varying vec4 weights;

void vertex() {
	original_position = CUSTOM0;
	weights = COLOR;
}

void fragment() {
	float coverage = weights.a * alpha_gain;
	if (coverage <= alpha_ref || original_position.w < 0.0 || original_position.w > 1.0) {
		discard;
	}
	vec2 offset = texture(field_atlas, UV).rg * sample_gain * (falloff.y - field_mix)
		+ field_base * field_mix;
	float radial = clamp(falloff.y - distance(original_position.xyz, center) * falloff.x, 0.0, 1.0) + falloff.z;
	COLOR = vec4(weights.rg * red_green_gain * offset, coverage * radial * red_green_gain, coverage);
}
