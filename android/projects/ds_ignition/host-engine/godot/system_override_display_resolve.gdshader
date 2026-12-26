shader_type canvas_item;
render_mode unshaded, blend_disabled;

uniform float source_alpha_gain = 1.0;
uniform bool action_enabled = false;
uniform sampler2D action_warp : filter_nearest, repeat_disable;
uniform sampler2D action_glow_1 : filter_linear, repeat_disable;
uniform sampler2D action_glow_2 : filter_linear, repeat_disable;
uniform sampler2D action_glow_3 : filter_linear, repeat_disable;

vec3 glow(sampler2D source, vec2 uv) {
	return texture(source, uv + 0.5 / vec2(textureSize(source, 0))).rgb;
}

void fragment() {
	vec4 board = texture(TEXTURE, UV);
	if (action_enabled) {
		vec4 field = texture(action_warp, UV);
		vec2 displaced = UV + (field.rg * 0.08 - 0.04) * field.b;
		float mask = texture(action_warp, displaced).a;
		board = mix(board, texture(TEXTURE, displaced), mask * mask);
		board.rgb += glow(action_glow_1, UV) + glow(action_glow_2, UV) + glow(action_glow_3, UV);
	}
	// The original resolve copies already blended RGB and carries the board coverage separately.
	COLOR = vec4(board.rgb, board.a * source_alpha_gain);
}
