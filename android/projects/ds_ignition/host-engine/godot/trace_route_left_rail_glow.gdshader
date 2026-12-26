shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, depth_test_disabled, depth_draw_never, blend_add;

uniform mat4 source_clip;
uniform vec3 uv_rows[2];
uniform vec3 ambient;
uniform vec3 light_direction[4];
uniform vec3 light_color[4];
uniform sampler2D atlas : filter_linear_mipmap, repeat_enable;
uniform vec4 scissor;
uniform float alpha_reference;
varying vec3 local_normal;
varying vec2 scan_uv;
varying vec4 tint;

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	POSITION = vec4(clip.x * 4.0 + clip.w * (1281.0 / 320.0 - 1.0), -clip.y + clip.w / 720.0, clip.w - clip.z, clip.w);
	vec3 raw_uv = vec3(UV.x, 1.0 - UV.y, 1.0);
	scan_uv = vec2(dot(raw_uv, uv_rows[0]), 1.0 - dot(raw_uv, uv_rows[1]));
	local_normal = normalize(NORMAL);
	tint = COLOR;
}

void fragment() {
	vec2 point = FRAGCOORD.xy;
	if (any(lessThan(point, scissor.xy)) || any(greaterThanEqual(point, scissor.zw))) {
		discard;
	}
	vec4 image = textureLod(atlas, scan_uv, 0.0);
	float alpha = image.a * tint.a;
	if (alpha < alpha_reference) {
		discard;
	}
	vec3 lighting = ambient;
	vec3 normal = FRONT_FACING ? local_normal : -local_normal;
	for (int i = 0; i < 4; ++i) {
		lighting += clamp(dot(normal, light_direction[i]) * light_color[i], vec3(0.0), vec3(1.0));
	}
	vec3 encoded = clamp(image.rgb * tint.rgb * lighting * alpha, vec3(0.0), vec3(1.0));
	ALBEDO = encoded;
	ALPHA = 1.0;
}
