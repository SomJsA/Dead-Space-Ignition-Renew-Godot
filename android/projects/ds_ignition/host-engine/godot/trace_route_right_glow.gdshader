shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, depth_draw_opaque;

uniform mat4 source_clip;
uniform sampler2D glow_atlas : filter_linear_mipmap, repeat_enable;
uniform float pane;
uniform bool coverage_pass;
uniform bool opaque_blocker;
uniform float alpha_reference;
uniform vec3 uv_rows[2];
uniform vec3 ambient;
uniform vec3 light_direction[4];
uniform vec3 light_color[4];
varying vec3 normal_local;
varying vec4 tint;
varying vec2 atlas_uv;

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	float shift = pane + float(coverage_pass);
	float offset = (1281.0 + 128.0 * shift - 2176.0) / 256.0 - 1.0;
	POSITION = vec4(clip.x * 5.0 + clip.w * offset, -clip.y + clip.w / 720.0, clip.w - clip.z, clip.w);
	normal_local = normalize(NORMAL);
	tint = COLOR;
	vec3 uv = vec3(UV, 1.0);
	atlas_uv = vec2(dot(uv_rows[0], uv), 1.0 - dot(uv_rows[1], uv));
}

void fragment() {
	float x = FRAGCOORD.x - 64.0 * (pane + float(coverage_pass));
	if (x < 0.0 || x >= 64.0) {
		discard;
	}
	if (opaque_blocker) {
		ALBEDO = vec3(0.0);
	} else {
		vec4 atlas = textureLod(glow_atlas, atlas_uv, 1.0);
		float alpha = atlas.a * tint.a;
		if (alpha < alpha_reference) {
			discard;
		}
		vec3 lighting = ambient;
		vec3 normal = normalize(normal_local);
		for (int index = 0; index < 4; index++) {
			lighting += clamp(dot(normal, light_direction[index]) * light_color[index], vec3(0.0), vec3(1.0));
		}
		vec3 encoded = coverage_pass ? vec3(alpha) : clamp(atlas.rgb * tint.rgb * lighting, vec3(0.0), vec3(1.0)) * alpha;
		ALBEDO = OUTPUT_IS_SRGB ? encoded : mix(encoded / 12.92, pow((encoded + vec3(0.055)) / 1.055, vec3(2.4)),
			step(vec3(0.04045), encoded));
	}
}
