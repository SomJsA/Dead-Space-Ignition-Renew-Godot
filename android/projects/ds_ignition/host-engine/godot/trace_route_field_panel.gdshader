shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled, depth_test_disabled, depth_draw_never;

uniform mat4 source_clip;
uniform vec3 uv_rows[6];
uniform sampler2D plaid : filter_linear, repeat_enable;
uniform sampler2D coverage_map : filter_linear, repeat_disable;
uniform sampler2D terrain : filter_linear, repeat_disable;
uniform bool has_terrain;
uniform sampler2D field_world : filter_linear, repeat_disable;
uniform sampler2D player : filter_nearest, repeat_disable;
uniform vec2 player_origin;
uniform bool has_player;
uniform bool has_field_refraction;
uniform sampler2D refraction_guide : filter_linear, repeat_disable;
uniform bool has_field_bloom;
uniform sampler2D field_light_half : filter_linear, repeat_disable;
uniform sampler2D field_light_quarter : filter_linear, repeat_disable;
uniform sampler2D field_light_eighth : filter_linear, repeat_disable;
uniform vec4 field_rect;
uniform vec4 transition;
uniform vec2 crop_origin;
uniform vec2 crop_extent;
uniform float coverage_threshold;
uniform float panel_right;
uniform bool coverage_pass;

varying vec2 scan_uv;
varying vec2 pattern_uv;
varying vec2 coverage_uv;
varying vec2 field_uv;
varying vec4 tint;

vec2 transform_uv(vec2 uv, vec3 first, vec3 second) {
	vec3 raw = vec3(uv, 1.0);
	return vec2(dot(raw, first), 1.0 - dot(raw, second));
}

void vertex() {
	vec4 clip = source_clip * vec4(VERTEX, 1.0);
	vec2 full_size = vec2(1280.0, 720.0);
	vec2 viewport_extent = crop_extent * vec2(2.0, 1.0);
	vec2 pane_shift = vec2(float(coverage_pass) * crop_extent.x, 0.0);
	vec2 offset = (full_size + vec2(1.0) - 2.0 * crop_origin + 2.0 * pane_shift) / viewport_extent - vec2(1.0);
	POSITION = vec4(vec2(clip.x, -clip.y) * (full_size / viewport_extent) + clip.w * offset, clip.w - clip.z, clip.w);
	scan_uv = transform_uv(UV, uv_rows[0], uv_rows[1]);
	pattern_uv = transform_uv(UV2, uv_rows[2], uv_rows[3]);
	coverage_uv = transform_uv(CUSTOM0.zw, uv_rows[4], uv_rows[5]);
	field_uv = vec2(CUSTOM0.x, 1.0 - CUSTOM0.y);
	tint = COLOR;
}

vec3 sample_ground(vec2 uv) {
	vec2 world_uv = mix(field_rect.xy, field_rect.zw, uv);
	vec3 ground = texture(field_world, world_uv).rgb;
	if (has_terrain) {
		vec2 terrain_uv = vec2(uv.x * 0.5, uv.y);
		ground += texture(terrain, terrain_uv).rgb + texture(terrain, terrain_uv + vec2(0.5, 0.0)).rgb;
	}
	return ground;
}

vec3 sample_player(vec2 uv) {
	if (!has_player) {
		return vec3(0.0);
	}
	vec2 world_uv = mix(field_rect.xy, field_rect.zw, uv);
	vec2 actor_uv = (world_uv * vec2(1280.0, 720.0) - player_origin) / 64.0;
	if (all(greaterThanEqual(actor_uv, vec2(0.0))) && all(lessThan(actor_uv, vec2(1.0)))) {
		return texture(player, actor_uv).rgb;
	}
	return vec3(0.0);
}

vec2 guide_uv(vec2 uv) {
	vec2 extent = vec2(textureSize(refraction_guide, 0));
	vec2 limit = extent * vec2(0.5, 1.0) - 0.5;
	return clamp(uv * vec2(640.0, 360.0), vec2(0.5), limit) / extent;
}

vec3 sampled_field(vec2 uv, vec3 base) {
	if (!has_field_refraction) {
		return base;
	}
	vec2 patch = guide_uv(uv);
	vec2 opacity = texture(refraction_guide, patch + vec2(0.5, 0.0)).rg;
	vec3 guide = texture(refraction_guide, patch).rgb + vec3(128.0 / 255.0, 128.0 / 255.0, 0.0) * (1.0 - opacity.g);
	vec2 moved = uv + (guide.rg * 0.08 - vec2(0.04)) * guide.b;
	float alpha = texture(refraction_guide, guide_uv(moved) + vec2(0.5, 0.0)).r;
	if (alpha <= 0.0) {
		return base;
	}
	return mix(base, sample_ground(moved) + sample_player(moved), alpha * alpha);
}

void fragment() {
	float pane_x = FRAGCOORD.x - float(coverage_pass) * crop_extent.x;
	float coverage = texture(coverage_map, coverage_uv).a * tint.a;
	if (coverage < coverage_threshold || pane_x < 0.0 || pane_x >= crop_extent.x ||
			pane_x + crop_origin.x >= panel_right) {
		discard;
	}
	vec3 encoded = vec3(coverage);
	if (!coverage_pass) {
		vec3 substrate = sample_ground(field_uv);
		if (has_field_refraction) {
			substrate = sampled_field(field_uv, substrate + sample_player(field_uv));
		}
		if (has_field_bloom) {
			vec3 light = texture(field_light_half, field_uv + vec2(0.5) / vec2(textureSize(field_light_half, 0))).rgb;
			light += texture(field_light_quarter, field_uv + vec2(0.5) / vec2(textureSize(field_light_quarter, 0))).rgb;
			light += texture(field_light_eighth, field_uv + vec2(0.5) / vec2(textureSize(field_light_eighth, 0))).rgb;
			substrate += 0.8 * light;
		}
		if (!has_field_refraction) {
			substrate += sample_player(field_uv);
		}
		float attenuation = (1.0 - texture(plaid, scan_uv).a) * (1.0 - texture(plaid, pattern_uv).a);
		vec3 field = clamp(substrate, vec3(0.0), vec3(1.0)) * attenuation;
		encoded = mix(field, transition.rgb, transition.a) * tint.rgb;
	}
	ALBEDO = OUTPUT_IS_SRGB ? encoded : mix(encoded / 12.92, pow((encoded + vec3(0.055)) / 1.055, vec3(2.4)),
		step(vec3(0.04045), encoded));
}
