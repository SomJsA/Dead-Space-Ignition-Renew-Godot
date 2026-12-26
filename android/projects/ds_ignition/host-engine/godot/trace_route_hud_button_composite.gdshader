shader_type canvas_item;
render_mode unshaded, blend_add;

void fragment() {
	vec2 base_uv = vec2(UV.x * 0.5, UV.y);
	vec3 ring = texture(TEXTURE, base_uv).rgb;
	vec3 glyph = texture(TEXTURE, base_uv + vec2(0.5, 0.0)).rgb;
	COLOR = vec4(clamp(ring + glyph, vec3(0.0), vec3(1.0)), 1.0);
}
