uniform bool original_code_blend = false;
uniform vec2 original_pixel_center = vec2(0.0);

vec3 display_color(vec3 srgb, bool output_is_srgb) {
	if (original_code_blend || output_is_srgb) {
		return srgb;
	}
	return mix(srgb / 12.92,
		pow((max(srgb, vec3(0.0)) + 0.055) / 1.055, vec3(2.4)),
		greaterThan(srgb, vec3(0.04045)));
}

vec4 display_position(vec4 clip, bool zero_to_one_clip) {
	float z = clip.w - clip.z * (zero_to_one_clip ? 1.0 : 2.0);
	vec2 center_ndc = original_pixel_center / vec2(640.0, 360.0);
	return vec4(vec2(clip.x, -clip.y) + center_ndc * clip.w, z, clip.w);
}
