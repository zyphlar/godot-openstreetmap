shader_type spatial;

#include "res://addons/openstreetmap/materials/vertex_color.gdshaderinc"

// UV.x is 1 for red, 2 for yellow and 3 for green lamps, 4 for people who wait and 5 for those who walk, and UV.y is the half of the cycle that a light belongs to
uniform float cycle_seconds = 40.0;
// Traffic sets this so that cars see the same lights, and lights run on their own below zero
uniform float clock = -1.0;
uniform float brightness = 3.0;
// Lit lamps look as large as from this distance when they're farther away, and lower it for more visible lights
uniform float full_size_distance = 45.0;
uniform float max_growth = 3.0;
varying flat float lit;

// UV2 is the place on a lamp, measured from its center to the right and up
void vertex() {
	float time = fract((clock < 0.0 ? TIME : clock) / cycle_seconds + 0.5 * UV.y);
	float lamp = time < 0.4 ? 3.0 : (time < 0.48 ? 2.0 : 1.0);
	if (UV.x > 3.5) {
		// The sign to wait blinks while cars have yellow
		float waits = time < 0.4 ? 0.0 : (time < 0.48 ? step(0.5, fract(time * cycle_seconds)) : 1.0);
		lit = UV.x > 4.5 ? 1.0 - step(0.4, time) : waits;
	} else {
		lit = 1.0 - step(0.5, abs(UV.x - lamp));
	}
	if (lit > 0.5) {
		float distance_to_camera = distance((MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz, CAMERA_POSITION_WORLD);
		float growth = clamp(distance_to_camera / full_size_distance - 1.0, 0.0, max_growth);
		vec3 right = normalize(cross(vec3(0.0, 1.0, 0.0), NORMAL));
		VERTEX += growth * (right * UV2.x + vec3(0.0, UV2.y, 0.0)) + 0.002 * distance_to_camera * NORMAL;
	}
}

void fragment() {
	vec3 color = linear_vertex_color(COLOR.rgb);
	ALBEDO = color;
	ROUGHNESS = 0.6;
	if (UV.x > 0.5) {
		ALBEDO = color * mix(0.12, 1.0, lit);
		EMISSION = color * lit * brightness;
	}
}
