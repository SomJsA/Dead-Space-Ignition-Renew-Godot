shader_type canvas_item;
render_mode unshaded, blend_disabled;

uniform bool decode_rendering_device = true;
uniform bool use_present_gamma = false;
uniform sampler2D present_gamma : filter_nearest, repeat_disable;

void fragment() {
	vec3 presented = texture(TEXTURE, UV).rgb;
	// The mobile render target encodes sRGB on output. The original UI blended
	// its source code values directly, so remove the additional encoding here.
	if (decode_rendering_device) {
		presented = mix(presented / 12.92, pow((presented + 0.055) / 1.055, vec3(2.4)),
			greaterThan(presented, vec3(0.04045)));
	}
	if (use_present_gamma) {
		ivec3 index = ivec3(clamp(floor(presented * 255.0 + 0.5), 0.0, 255.0));
		presented = vec3(texelFetch(present_gamma, ivec2(index.r, 0), 0).r,
			texelFetch(present_gamma, ivec2(index.g, 0), 0).g,
			texelFetch(present_gamma, ivec2(index.b, 0), 0).b);
	}
	COLOR = vec4(presented, 1.0);
}
