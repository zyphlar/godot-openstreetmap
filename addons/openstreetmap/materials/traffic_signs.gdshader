shader_type spatial;

#include "res://addons/openstreetmap/materials/vertex_color.gdshaderinc"

// UV.x is 1 for red, 2 for yellow and 3 for green lamps, and UV.y is the half of the cycle that a light belongs to
uniform float cycle_seconds = 40.0;
uniform float brightness = 2.0;

void fragment() {
	vec3 color = linear_vertex_color(COLOR.rgb);
	ALBEDO = color;
	ROUGHNESS = 0.6;
	if (UV.x > 0.5) {
		float time = fract(TIME / cycle_seconds + 0.5 * UV.y);
		float lamp = time < 0.4 ? 3.0 : (time < 0.48 ? 2.0 : 1.0);
		float lit = 1.0 - step(0.5, abs(UV.x - lamp));
		ALBEDO = color * mix(0.12, 1.0, lit);
		EMISSION = color * lit * brightness;
	}
}
