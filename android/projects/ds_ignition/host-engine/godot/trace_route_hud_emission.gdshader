shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, depth_test_disabled, depth_draw_never, blend_add;

uniform mat4 source_clip;
uniform vec4 source_scissor;
uniform vec4 viewport_crop = vec4(0.0, 0.0, 320.0, 720.0);
uniform vec2 atlas_pane = vec2(0.0, 320.0);
uniform sampler2D base_layer : filter_linear_mipmap, repeat_enable;
uniform sampler2D scan_layer : filter_linear, repeat_enable;
uniform vec3 uv_transform[4];
uniform bool scanner;
uniform bool sum_guest_values;
uniform bool sample_mipmaps;
uniform float alpha_scale = 1.0;
uniform float alpha_test = 0.0;
uniform vec2 texture_mix = vec2(1.0, 0.0);
varying vec4 tint;
varying vec4 sample_uv;

vec3 srgb_to_linear(vec3 encoded) {
	return mix(encoded / 12.92, pow((encoded + vec3(0.055)) / 1.055, vec3(2.4)),
		step(vec3(0.04045), encoded));
}

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	vec2 local_size = vec2(atlas_pane.y, viewport_crop.w);
	vec2 offset = (vec2(1281.0, 721.0) - 2.0 * viewport_crop.xy + vec2(2.0 * atlas_pane.x, 0.0))
		/ local_size - vec2(1.0);
	vec2 projected = clip.xy * vec2(1280.0, -720.0) / local_size + clip.w * offset;
	POSITION = vec4(projected, clip.w - clip.z, clip.w);
	tint = COLOR;
	if (scanner) {
		vec3 uv0 = vec3(UV, 1.0);
		vec3 uv1 = vec3(UV2, 1.0);
		sample_uv = vec4(dot(uv_transform[0], uv0), 1.0 - dot(uv_transform[1], uv0),
			dot(uv_transform[2], uv1), 1.0 - dot(uv_transform[3], uv1));
	} else {
		sample_uv = vec4(UV, vec2(0.0));
	}
}

void fragment() {
	vec2 local = FRAGCOORD.xy - vec2(atlas_pane.x, 0.0);
	vec2 pixel = local + viewport_crop.xy;
	if (local.x < 0.0 || local.x >= viewport_crop.z || any(lessThan(pixel, source_scissor.xy))
			|| any(greaterThanEqual(pixel, source_scissor.zw))) {
		discard;
	}
	vec4 base = sample_mipmaps ? texture(base_layer, sample_uv.xy) : textureLod(base_layer, sample_uv.xy, 0.0);
	float weight = tint.a * alpha_scale;
	vec3 emission = base.rgb;
	if (scanner) {
		emission = texture(scan_layer, sample_uv.zw).rgb * mix(vec3(1.0), base.rgb, texture_mix.y);
	} else {
		weight *= base.a;
	}
	if (weight < alpha_test) {
		discard;
	}
	// The source blend operates on UNORM values. The Godot spatial target encodes sRGB.
	vec3 contribution = clamp(emission * tint.rgb * (texture_mix.x * weight), vec3(0.0), vec3(1.0));
	ALBEDO = (OUTPUT_IS_SRGB || sum_guest_values) ? contribution : srgb_to_linear(contribution);
	ALPHA = 1.0;
}
