uniform mat4 source_clip;
uniform vec4 field_rect;
uniform vec3 uv_rows[2];
uniform vec3 source_material = vec3(1.0, 1.0, 0.0);
uniform bool use_vertex_tint = false;
#ifdef FIELD_MIPMAPS
uniform sampler2D source_atlas : filter_linear_mipmap, repeat_enable;
#else
uniform sampler2D source_atlas : filter_linear, repeat_enable;
#endif
varying vec2 sample_uv;
varying vec4 vertex_tint;

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	vec2 span = field_rect.zw - field_rect.xy;
	vec2 middle = field_rect.xy + field_rect.zw - vec2(1.0);
	POSITION = vec4(clip.xy * vec2(span.x, -span.y) +
		clip.w * (middle + vec2(1.0 / 1280.0, 1.0 / 720.0)), clip.w - clip.z, clip.w);
	vec3 coordinate = vec3(UV, 1.0);
	sample_uv = vec2(dot(uv_rows[0], coordinate), 1.0 - dot(uv_rows[1], coordinate));
	vertex_tint = COLOR;
}

void fragment() {
	vec2 pixel = (FRAGCOORD.xy - vec2(0.5)) / vec2(1280.0, 720.0);
	vec4 sample = texture(source_atlas, sample_uv) * (use_vertex_tint ? vertex_tint : vec4(1.0));
	float weight = sample.a * source_material.y;
	if (weight < source_material.z || any(lessThan(pixel, field_rect.xy)) ||
			any(greaterThanEqual(pixel, field_rect.zw))) {
		discard;
	}
	vec3 encoded = clamp(sample.rgb * source_material.x, vec3(0.0), vec3(1.0));
	ALBEDO = OUTPUT_IS_SRGB ? encoded : mix(encoded / 12.92, pow((encoded + vec3(0.055)) / 1.055, vec3(2.4)),
		step(vec3(0.04045), encoded));
#ifndef FIELD_OVERWRITE
	ALPHA = weight;
#endif
}
