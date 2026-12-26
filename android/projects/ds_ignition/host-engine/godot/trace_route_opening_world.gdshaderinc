uniform mat4 source_clip;
uniform vec4 field_rect;
uniform vec3 directions[4];
uniform vec3 colors[4];
uniform vec3 ambient;
#ifdef OPENING_ARC
uniform vec4 arc_tint;
uniform vec3 arc_emission;
uniform float alpha_reference;
varying vec4 vertex_tint;
#else
uniform float gain;
uniform sampler2D source_atlas : filter_linear_mipmap, repeat_enable;
#endif

varying vec3 source_normal;

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	vec2 span = field_rect.zw - field_rect.xy;
	vec2 middle = field_rect.xy + field_rect.zw - vec2(1.0);
	POSITION = vec4(clip.xy * vec2(span.x, -span.y) + clip.w * (middle + vec2(1.0 / 1280.0, 1.0 / 720.0)),
		clip.w - clip.z, clip.w);
	source_normal = NORMAL;
#ifdef OPENING_ARC
	vertex_tint = COLOR;
#endif
}

void fragment() {
	vec2 pixel = (FRAGCOORD.xy - vec2(0.5)) / vec2(1280.0, 720.0);
	if (any(lessThan(pixel, field_rect.xy)) || any(greaterThanEqual(pixel, field_rect.zw))) {
		discard;
	}
	vec3 light = ambient;
	for (int i = 0; i < 4; i++) {
		light += clamp(dot(source_normal, directions[i]) * colors[i], vec3(0.0), vec3(1.0));
	}
#ifdef OPENING_ARC
	float coverage = vertex_tint.a * arc_tint.a;
	if (coverage < alpha_reference) {
		discard;
	}
	vec3 encoded = clamp(vertex_tint.rgb * arc_tint.rgb * light + arc_emission, vec3(0.0), vec3(1.0));
	ALPHA = coverage;
#else
	vec4 texel = texture(source_atlas, vec2(UV.x, 1.0 - UV.y));
	vec3 encoded = clamp(texel.rgb * light * gain, vec3(0.0), vec3(1.0));
#endif
	ALBEDO = OUTPUT_IS_SRGB ? encoded : mix(encoded / 12.92, pow((encoded + vec3(0.055)) / 1.055, vec3(2.4)),
		step(vec3(0.04045), encoded));
#ifdef OPENING_OVERLAY
	ALPHA = texel.a;
#endif
}
