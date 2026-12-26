shader_type spatial;
render_mode unshaded;

uniform float track_origin = 0.0;

float rule(float coordinate) {
	float delta = abs(fract(coordinate + 0.5) - 0.5);
	return 1.0 - smoothstep(0.035, 0.035 + fwidth(coordinate), delta);
}

void fragment() {
	float lateral = (UV.x - 0.5) * 17.0;
	float along = track_origin - (UV.y - 0.5) * 56.0;
	float grid = max(rule(lateral / 2.0), rule(along / 4.0));
	ALBEDO = mix(vec3(0.035, 0.058, 0.092), vec3(0.13, 0.23, 0.34), grid * 0.7);
}
