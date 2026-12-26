shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, shadows_disabled, fog_disabled, depth_test_disabled, depth_draw_never;

uniform mat4 source_view;
uniform mat4 source_projection;
uniform vec4 field_rect;
uniform float source_spin;
uniform vec4 source_uv;
uniform float source_gain;
uniform float alpha_reference;
uniform bool view_space_billboard;
uniform bool per_particle_spin;
uniform sampler2D source_atlas : filter_linear_mipmap, repeat_enable;

varying vec2 atlas_uv;
varying vec4 tint;

void vertex() {
	vec2 corner = VERTEX.xy * INSTANCE_CUSTOM.xy;
	float spin = per_particle_spin ? INSTANCE_CUSTOM.z : source_spin;
	float angle = fract(spin / TAU + 0.5) * TAU - PI;
	float cs = cos(angle);
	float sn = sin(angle);
	vec3 offset = vec3(corner.y * cs - corner.x * sn, corner.x * cs + corner.y * sn, 0.0);
	vec4 view_position;
	if (view_space_billboard) {
		view_position = source_view * vec4(MODEL_MATRIX[3].xyz, 1.0) + vec4(offset, 0.0);
		vec2 uv = VERTEX.yx * 0.5 + 0.5 + source_uv.xy;
		atlas_uv = vec2(uv.x, 1.0 - uv.y);
	} else {
		vec3 world = MODEL_MATRIX[3].xyz + offset;
		view_position = source_view * vec4(world, 1.0);
		atlas_uv = (world.xy + source_uv.xy) * source_uv.zw;
	}
	vec4 clip = source_projection * view_position;
	vec2 span = field_rect.zw - field_rect.xy;
	vec2 middle = field_rect.xy + field_rect.zw - vec2(1.0);
	POSITION = vec4(clip.xy * vec2(span.x, -span.y) + clip.w * (middle + vec2(1.0 / 1280.0, 1.0 / 720.0)),
		clip.w - clip.z, clip.w);
	tint = COLOR;
}

void fragment() {
	vec2 pixel = (FRAGCOORD.xy - vec2(0.5)) / vec2(1280.0, 720.0);
	vec4 source = texture(source_atlas, atlas_uv);
	float alpha = source.a * tint.a;
	if (alpha < alpha_reference || any(lessThan(pixel, field_rect.xy)) ||
			any(greaterThanEqual(pixel, field_rect.zw))) {
		discard;
	}
	vec3 encoded = clamp(source.rgb * source_gain * tint.rgb, vec3(0.0), vec3(1.0));
	ALBEDO = OUTPUT_IS_SRGB ? encoded : mix(encoded / 12.92, pow((encoded + vec3(0.055)) / 1.055, vec3(2.4)),
		step(vec3(0.04045), encoded));
	ALPHA = alpha;
}
