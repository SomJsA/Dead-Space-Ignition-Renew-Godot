shader_type canvas_item;
render_mode unshaded, blend_disabled;

uniform sampler2D board : repeat_disable, filter_linear;
uniform sampler2D distortion : repeat_disable, filter_linear;
uniform sampler2D glow0 : repeat_disable, filter_linear;
uniform sampler2D glow1 : repeat_disable, filter_linear;
uniform sampler2D glow2 : repeat_disable, filter_linear;
uniform sampler2D original_backdrop : repeat_disable, filter_linear;
uniform sampler2D hud_tools : repeat_disable, filter_nearest;
uniform sampler2D present_gamma : repeat_disable, filter_nearest;
uniform bool present_gamma_enabled = false;
uniform vec4 hud_region;
uniform bool hud_tools_active = false;

uniform vec2 uv_origin;
uniform vec2 uv_horizontal = vec2(1.0, 0.0);
uniform vec2 uv_vertical = vec2(0.0, 1.0);

uniform vec3 glow0_weight = vec3(1.0);
uniform vec3 glow1_weight = vec3(1.0);
uniform vec3 glow2_weight = vec3(1.0);
uniform vec3 scene_scale = vec3(1.0);
uniform vec3 scene_bias = vec3(0.0);
uniform vec2 saturation = vec2(1.0);
uniform vec3 position_and_board = vec3(0.0, 2.0, 0.0);
uniform vec4 luma_and_brightness = vec4(0.114, 0.299, 0.587, 0.5);
uniform bool flat_composition = false;
uniform float flat_mid_glow_gain = 1.0;
uniform bool layer_board_over_backdrop = false;
uniform bool board_premultiplied = false;
uniform bool intro_shade_active = false;
uniform vec4 intro_shade_rect;
uniform vec4 intro_shade_alpha;

vec4 read_board(vec2 coordinate) {
	vec4 base = texture(board, coordinate);
	if (layer_board_over_backdrop) {
		vec3 backdrop = texture(original_backdrop, coordinate).rgb;
		if (intro_shade_active) {
			vec2 p = coordinate * vec2(1280.0, 720.0) - 0.5;
			vec2 q = (p - intro_shade_rect.xy) / (intro_shade_rect.zw - intro_shade_rect.xy);
			float alpha = q.x + q.y <= 1.0
				? dot(intro_shade_alpha.xyw, vec3(1.0 - q.x - q.y, q.x, q.y))
				: dot(intro_shade_alpha.zyw, vec3(q.x + q.y - 1.0, 1.0 - q.y, 1.0 - q.x));
			backdrop = floor(backdrop * (1.0 - alpha) * 255.0 + 0.5) / 255.0;
		}
		vec3 composed = board_premultiplied ? base.rgb + backdrop * (1.0 - base.a) : mix(backdrop, base.rgb, base.a);
		base = vec4(composed, 1.0);
	}
	if (hud_tools_active && all(greaterThanEqual(coordinate, hud_region.xy)) &&
			all(lessThan(coordinate, hud_region.xy + hud_region.zw))) {
		base = vec4(texture(hud_tools, (coordinate - hud_region.xy) / hud_region.zw).rgb, base.a);
	}
	return base;
}

vec3 read_glow(sampler2D image, vec2 coordinate) {
	return texture(image, coordinate + 0.5 / vec2(textureSize(image, 0))).rgb;
}

vec3 adjust_saturation(vec3 rgb, float scale) {
	float gray = dot(rgb, luma_and_brightness.yzx);
	return (rgb - vec3(gray)) * scale + vec3(gray);
}

vec3 apply_present_gamma(vec3 rgb) {
	ivec3 index = ivec3(floor(clamp(rgb, 0.0, 1.0) * 255.0 + 0.5));
	return vec3(texelFetch(present_gamma, ivec2(index.r, 0), 0).r,
		texelFetch(present_gamma, ivec2(index.g, 0), 0).r,
		texelFetch(present_gamma, ivec2(index.b, 0), 0).r);
}

void fragment() {
	vec2 uv = uv_origin + UV.x * uv_horizontal + UV.y * uv_vertical;
	vec4 base = read_board(uv);
	vec3 glow = read_glow(glow2, uv);
	vec3 middle_glow = read_glow(glow1, uv);
	vec3 fine_glow = read_glow(glow0, uv);
	if (flat_composition) {
		COLOR = vec4(base.rgb + (glow + middle_glow * flat_mid_glow_gain + fine_glow), base.a);
	} else {
		vec3 shift_data = texture(distortion, uv).rgb;
		vec2 displaced = uv + (shift_data.xy * position_and_board.z + position_and_board.x) * shift_data.z;
		float weight = texture(distortion, displaced).a;
		base += (read_board(displaced) - base) * (weight * weight);
		glow = glow * glow2_weight + middle_glow * glow1_weight + fine_glow * glow0_weight;
		glow = adjust_saturation(glow, saturation.x);
		vec3 rgb = (2.0 * glow + base.rgb * position_and_board.y) * scene_scale + scene_bias;
		COLOR = vec4(adjust_saturation(rgb, saturation.y) * luma_and_brightness.w, base.a);
	}
	if (present_gamma_enabled) {
		COLOR.rgb = apply_present_gamma(COLOR.rgb);
	}
}
