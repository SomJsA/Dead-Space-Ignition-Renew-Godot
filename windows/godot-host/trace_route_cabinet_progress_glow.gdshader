shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, shadows_disabled, fog_disabled, depth_draw_never;

uniform mat4 source_clip;
uniform mat4 source_world;
uniform vec4 eye;
uniform vec2 distance_fade;
uniform sampler2D lamp_colors : filter_nearest, repeat_disable;
uniform sampler2D scene_depth : filter_nearest, repeat_disable;
uniform bool use_scene_depth = false;
uniform bool signed_ndc_depth = false;

varying flat vec4 emitter;
varying float visibility;

void vertex() {
	vec4 local = vec4(VERTEX, 1.0);
	vec4 clip = source_clip * local;
	float depth_clip = clip.w - clip.z;
	if (use_scene_depth && signed_ndc_depth) {
		depth_clip = 2.0 * depth_clip - clip.w;
	}
	POSITION = vec4(clip.x, -clip.y, depth_clip, clip.w);
	emitter = textureLod(lamp_colors, vec2(UV2.x, 0.5), 0.0);
	float distance_from_eye = length(source_world * local - eye);
	visibility = 1.0 - clamp(distance_from_eye * distance_fade.y + distance_fade.x, 0.0, 1.0);
}

void fragment() {
	if (emitter.a <= 0.0 || visibility <= 0.0) {
		discard;
	}
	if (use_scene_depth) {
		vec3 encoded = texelFetch(scene_depth, 2 * ivec2(FRAGCOORD.xy), 0).rgb;
		float occluder = dot(round(encoded * 255.0), vec3(65536.0, 256.0, 1.0)) / 2147483648.0;
		if (FRAGCOORD.z < occluder) {
			discard;
		}
	}
	vec3 rgb = clamp(emitter.rgb, vec3(0.0), vec3(1.0));
	ALBEDO = OUTPUT_IS_SRGB ? rgb : mix(rgb / 12.92, pow((rgb + vec3(0.055)) / vec3(1.055), vec3(2.4)),
		step(vec3(0.04045), rgb));
	ALPHA = visibility * emitter.a;
}
