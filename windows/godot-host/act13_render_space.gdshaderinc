// Original Xenos clip depth runs from 0 at the near plane to w at the far plane.
// Godot reverses it, with the far plane at -w in Compatibility and 0 in Mobile.
float act13_clip_z(vec4 source_clip, float clip_space_far) {
	return source_clip.w - (1.0 - clip_space_far) * source_clip.z;
}

// A backdrop quad sits just in front of the far plane.
float act13_backdrop_z(float clip_space_far) {
	return mix(clip_space_far, 1.0, 0.0005);
}

// Capture textures and lighting constants use encoded RGB. The 3D renderer
// expects linear output in Mobile and Forward+, and encoded output in Compatibility.
vec3 act13_output_color(vec3 code_color, bool output_is_srgb) {
	if (output_is_srgb) {
		return code_color;
	}
	return mix(code_color / 12.92,
		pow((max(code_color, vec3(0.0)) + 0.055) / 1.055, vec3(2.4)),
		greaterThan(code_color, vec3(0.04045)));
}
