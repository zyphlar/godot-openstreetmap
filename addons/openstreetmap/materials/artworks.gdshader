shader_type spatial;

#include "res://addons/openstreetmap/materials/vertex_color.gdshaderinc"

// UV is how metallic and how rough the surface is. Where the alpha is zero UV2 is a place on a mural in meters, and UV.x tells murals apart
varying vec4 paint;

void vertex() {
	paint = COLOR;
}

vec3 mural_color(vec2 place, float seed) {
	vec2 p = place * 0.7 + vec2(seed * 1.7, seed * 0.6);
	for (int i = 1; i < 4; i++) {
		p += vec2(0.6, 0.45) * sin(p.yx * float(i) * 1.3 + vec2(seed, 1.3 * seed)) / float(i);
	}
	float band = floor(fract(0.35 * (p.x + p.y)) * 5.0);
	vec3 color = 0.5 + 0.42 * cos(6.28 * (vec3(0.0, 0.33, 0.62) + 0.17 * band + 0.13 * seed));
	return color * (band == 4.0 ? 0.35 : 1.0);
}

void fragment() {
	bool is_mural = paint.a < 0.5;
	ALBEDO = linear_vertex_color(is_mural ? mural_color(UV2, UV.x) : paint.rgb);
	METALLIC = is_mural ? 0.0 : UV.x;
	ROUGHNESS = is_mural ? 0.9 : UV.y;
}
