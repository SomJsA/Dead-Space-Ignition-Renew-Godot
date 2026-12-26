shader_type canvas_item;
render_mode unshaded, blend_add;

uniform sampler2D glow_half : filter_linear, repeat_disable;
uniform sampler2D glow_quarter : filter_linear, repeat_disable;
uniform sampler2D glow_eighth : filter_linear, repeat_disable;
uniform vec4 scene_bounds;

void fragment() {
	vec2 uv = scene_bounds.xy + UV * scene_bounds.zw;
	vec3 value = texture(glow_half, uv + vec2(0.5) / vec2(textureSize(glow_half, 0))).rgb;
	value += texture(glow_quarter, uv + vec2(0.5) / vec2(textureSize(glow_quarter, 0))).rgb;
	value += texture(glow_eighth, uv + vec2(0.5) / vec2(textureSize(glow_eighth, 0))).rgb;
	COLOR = vec4(0.8 * value, 1.0);
}
