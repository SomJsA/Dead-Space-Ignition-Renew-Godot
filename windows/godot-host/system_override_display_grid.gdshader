shader_type canvas_item;

uniform vec4 atlas_bounds;
uniform float color_mix = 0.0;
uniform vec4 mix_luminance;
varying vec4 tile_tint;

void vertex() {
	tile_tint = COLOR;
}

void fragment() {
	vec4 tinted = texture(TEXTURE, clamp(UV, atlas_bounds.xy, atlas_bounds.zw)) * tile_tint;
	float luma = dot(tinted.rgb, mix_luminance.rgb) + mix_luminance.a;
	COLOR = vec4(mix(tinted.rgb, vec3(luma), color_mix), tinted.a);
}
