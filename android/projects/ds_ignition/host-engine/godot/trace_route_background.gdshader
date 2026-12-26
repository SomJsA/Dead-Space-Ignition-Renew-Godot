shader_type canvas_item;
render_mode unshaded, blend_disabled;

uniform sampler2D base_atlas : filter_linear, repeat_disable;
uniform sampler2D overlay_atlas : filter_linear, repeat_disable;
uniform vec4 layer_rects[3];
uniform vec4 layer_uvs[2];
uniform vec4 atlas_bounds[2];
uniform vec4 tints[3];
uniform vec4 shade[4];

vec2 atlas_uv(vec2 position, int layer) {
	vec4 rect = layer_rects[layer];
	vec2 fraction = (position - rect.xy) / (rect.zw - rect.xy);
	vec4 range = layer_uvs[layer];
	vec4 bounds = atlas_bounds[layer];
	return clamp(mix(range.xy, range.zw, fraction), bounds.xz, bounds.yw);
}

float inside_rect(vec2 position, int layer) {
	vec4 rect = layer_rects[layer];
	vec2 covered = step(rect.xy, position) * step(position, rect.zw);
	return covered.x * covered.y;
}

vec3 resolved(vec3 color) {
	return floor(clamp(color, 0.0, 1.0) * 255.0 + 0.5) / 255.0;
}

vec4 shade_at(vec2 position) {
	vec4 rect = layer_rects[2];
	vec2 fraction = clamp((position - rect.xy) / (rect.zw - rect.xy), 0.0, 1.0);
	// Xbox quad lists share the top-right to bottom-left diagonal.
	if (fraction.x + fraction.y <= 1.0) {
		return shade[0] * (1.0 - fraction.x - fraction.y) + shade[1] * fraction.x + shade[3] * fraction.y;
	}
	return shade[2] * (fraction.x + fraction.y - 1.0) + shade[1] * (1.0 - fraction.y) + shade[3] * (1.0 - fraction.x);
}

void fragment() {
	vec2 position = UV - (vec2(0.5) / vec2(1280.0, 720.0));
	vec4 base = texture(base_atlas, atlas_uv(position, 0)) * tints[0];
	vec4 overlay = texture(overlay_atlas, atlas_uv(position, 1)) * tints[1];
	vec3 color = resolved(base.rgb * base.a * inside_rect(position, 0));
	color = resolved(mix(color, overlay.rgb, overlay.a * inside_rect(position, 1)));
	vec4 tint = shade_at(position);
	color = resolved(mix(color, tint.rgb, tint.a * inside_rect(position, 2)));
	COLOR = vec4(color, 1.0);
}
