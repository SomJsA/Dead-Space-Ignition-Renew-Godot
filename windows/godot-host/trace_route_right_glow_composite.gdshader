shader_type canvas_item;
render_mode unshaded, blend_mix;

void fragment() {
	vec2 base_uv = vec2(UV.x * 0.25, UV.y);
	vec3 first = texture(TEXTURE, base_uv).rgb;
	float first_alpha = texture(TEXTURE, base_uv + vec2(0.25, 0.0)).r;
	vec3 second = texture(TEXTURE, base_uv + vec2(0.5, 0.0)).rgb;
	float second_alpha = texture(TEXTURE, base_uv + vec2(0.75, 0.0)).r;
	float alpha = first_alpha * (1.0 - second_alpha) + second_alpha;
	vec3 premul = first * (1.0 - second_alpha) + second;
	COLOR = vec4(premul / max(alpha, 0.000001), alpha);
}
