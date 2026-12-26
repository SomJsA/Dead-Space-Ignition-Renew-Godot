shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, blend_mix, depth_draw_never;

uniform mat4 source_clip;
uniform sampler2D base_layer : source_color, filter_linear, repeat_enable;
uniform sampler2D unorm_color : filter_linear_mipmap, repeat_enable;
uniform sampler2D scan_mask : filter_linear, repeat_enable;
uniform vec4 source_scissor;
uniform vec4 target_clip_transform = vec4(1.0, 1.0, 0.0, 0.0);
uniform vec3 backing_color;
uniform vec3 tint_color;
uniform float tint_amount;
uniform float intensity;
uniform float scan_amount;
uniform int channel;
uniform bool use_color_mipmaps;
uniform bool alpha_test_enabled;
uniform float alpha_test_reference;
varying vec2 scan_uv;
varying vec4 vertex_tint;

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	vec2 xy = vec2(clip.x, -clip.y) * target_clip_transform.xy +
		clip.w * target_clip_transform.zw;
	POSITION = vec4(xy, clip.w - clip.z, clip.w);
	scan_uv = CUSTOM0.xy;
	vertex_tint = COLOR;
}

void fragment() {
	vec2 pixel = FRAGCOORD.xy;
	if (pixel.x < source_scissor.x || pixel.y < source_scissor.y ||
			pixel.x >= source_scissor.z || pixel.y >= source_scissor.w) {
		discard;
	}
	if (channel == 0) {
		ALBEDO = texture(base_layer, UV).rgb;
	} else {
		vec4 primary = textureLod(unorm_color, UV, 0.0);
		vec4 secondary = textureLod(unorm_color, UV2, 0.0);
		if (use_color_mipmaps) {
			primary = texture(unorm_color, UV);
			secondary = texture(unorm_color, UV2);
		}
		float mask = textureLod(scan_mask, scan_uv, 0.0).a * vertex_tint.a * scan_amount;
		if (channel == 3 && alpha_test_enabled && mask < alpha_test_reference) {
			discard;
		}
		vec3 color = mix(mix(backing_color, secondary.rgb, secondary.a), primary.rgb, primary.a);
		color = mix(color, tint_color, tint_amount) * vertex_tint.rgb * intensity;
		vec3 probe = channel == 1 ? color : channel == 2 ? vec3(mask) : color * mask;
		ALBEDO = clamp(probe, vec3(0.0), vec3(1.0));
	}
	// Read encoded channels without compositing against the diagnostic background.
	ALPHA = 1.0;
}
