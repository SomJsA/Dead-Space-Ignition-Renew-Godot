shader_type spatial;
render_mode unshaded, BLEND_MODE, cull_disabled, shadows_disabled, fog_disabled, depth_draw_never;

uniform mat4 source_clip;
uniform sampler2D atlas : filter_linear_mipmap, repeat_enable;
uniform sampler2D active_meshes : filter_nearest, repeat_disable;
uniform float opacity = 1.0;

varying flat float enabled;

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	POSITION = vec4(clip.xy * vec2(1.0, -1.0) + vec2(1.0 / 1280.0, 1.0 / 720.0) * clip.w,
		clip.w - clip.z, clip.w);
	enabled = textureLod(active_meshes, vec2(UV2.x, 0.5), 0.0).r;
}

void fragment() {
	if (enabled < 0.5 || FRAGCOORD.y >= 368.0) {
		discard;
	}
	vec3 rgb = texture(atlas, UV).rgb;
	ALBEDO = OUTPUT_IS_SRGB ? rgb : mix(rgb / 12.92, pow((rgb + vec3(0.055)) / vec3(1.055), vec3(2.4)),
		step(vec3(0.04045), rgb));
	ALPHA = opacity;
}
