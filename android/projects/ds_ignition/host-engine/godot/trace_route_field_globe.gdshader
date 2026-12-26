shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, depth_draw_never, depth_test_disabled;

uniform mat4 source_clip;
uniform vec4 source_scissor;
uniform vec4 field_rect;
uniform sampler2D surface_layer : filter_linear, repeat_enable;
uniform sampler2D earth_layer : filter_linear, repeat_enable;
uniform vec3 uv_transform[4];
uniform vec3 source_eye;
uniform vec3 rim_color;
uniform vec3 sample_gain = vec3(1.0);
uniform vec3 rim_parameters;
uniform float alpha_scale = 1.0;
uniform float alpha_test = 0.0;

varying vec3 source_position;
varying vec3 source_normal;
varying vec4 sample_uv;
varying vec4 tint;

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	vec2 span = field_rect.zw - field_rect.xy;
	vec2 middle = field_rect.xy + field_rect.zw - vec2(1.0);
	POSITION = vec4(clip.xy * vec2(span.x, -span.y) +
		clip.w * (middle + vec2(1.0 / 1280.0, 1.0 / 720.0)), clip.w - clip.z, clip.w);
	vec3 uv = vec3(UV, 1.0);
	sample_uv = vec4(dot(uv_transform[0], uv), 1.0 - dot(uv_transform[1], uv),
		dot(uv_transform[2], uv), 1.0 - dot(uv_transform[3], uv));
	source_position = VERTEX;
	source_normal = normalize(NORMAL);
	tint = COLOR;
}

void fragment() {
	vec2 dimensions = vec2(1280.0, 720.0);
	vec2 point = (FRAGCOORD.xy - vec2(0.5)) / dimensions;
	vec2 pixel = (point - field_rect.xy) / (field_rect.zw - field_rect.xy) * dimensions + vec2(0.5);
	float alpha = tint.a * alpha_scale;
	if (alpha < alpha_test || any(lessThan(pixel, source_scissor.xy)) || any(greaterThanEqual(pixel, source_scissor.zw))) {
		discard;
	}
	vec3 earth = texture(earth_layer, sample_uv.zw).rgb;
	vec3 surface = texture(surface_layer, sample_uv.xy).rgb;
	vec3 color = (earth * sample_gain.y + surface * sample_gain.z) * tint.rgb;
	float angle = clamp(1.0 + dot(normalize(source_position - source_eye), normalize(source_normal)), 0.0, 1.0);
	float rim = clamp(pow(angle, rim_parameters.x) * rim_parameters.z + rim_parameters.y, 0.0, 1.0);
	vec3 encoded = clamp(mix(color, rim_color, rim) * sample_gain.x, vec3(0.0), vec3(1.0));
	ALBEDO = OUTPUT_IS_SRGB ? encoded : mix(encoded / 12.92, pow((encoded + vec3(0.055)) / 1.055, vec3(2.4)),
		step(vec3(0.04045), encoded));
	ALPHA = alpha;
}
