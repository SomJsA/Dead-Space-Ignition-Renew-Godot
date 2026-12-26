shader_type canvas_item;
render_mode unshaded, blend_disabled;

uniform sampler2D prior_coarse_glow : repeat_disable, filter_linear;
uniform bool has_history = false;
uniform bool write_core = false;

void fragment() {
	vec4 core = write_core ? COLOR : vec4(0.0);
	// Native draw 91DC8C768B3C03A0 adds the previously resolved 160 × 90
	// glow to the new 640 × 360 emission at ordinary pixel-centered UVs.
	vec4 history = has_history ? texture(prior_coarse_glow, SCREEN_UV) : vec4(0.0);
	COLOR = core + history * 0.125;
}
