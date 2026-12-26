shader_type canvas_item;
render_mode unshaded, blend_add;

void fragment() {
	vec4 accumulated = texture(TEXTURE, UV);
	// The 3D viewport displays its sum through sRGB. Decode before adding to the screen.
	vec3 rgb = mix(accumulated.rgb / 12.92, pow((accumulated.rgb + vec3(0.055)) / vec3(1.055), vec3(2.4)),
		step(vec3(0.04045), accumulated.rgb));
	COLOR = vec4(rgb, accumulated.a);
}
