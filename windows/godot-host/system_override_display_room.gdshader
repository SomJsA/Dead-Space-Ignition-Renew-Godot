shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, fog_disabled;

uniform sampler2D original_room : filter_linear, repeat_disable;

void vertex() {
	float z = CURRENT_RENDERER == RENDERER_COMPATIBILITY ? -0.9995 : 0.00005;
	POSITION = vec4(VERTEX.xy, z, 1.0);
}

void fragment() {
	ALBEDO = texture(original_room, vec2(UV.x, 1.0 - UV.y)).rgb;
}
