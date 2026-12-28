shader_type spatial;
render_mode cull_back, diffuse_lambert, specular_disabled;

#include "res://addons/openstreetmap/materials/vertex_color.gdshaderinc"

// The place of the loaded tiles in the scene, as west, north, east and south, which hides the simple ground below them
uniform vec4 tiles = vec4(0.0);
// Distant ground fades into this color, which should be the one of the sky
uniform vec3 haze : source_color = vec3(0.557, 0.824, 0.91);
uniform float haze_start = 800.0;
uniform float haze_end = 5000.0;

varying vec3 place;

void vertex() {
	place = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	if (place.x > tiles.x && place.x < tiles.z && place.z > tiles.y && place.z < tiles.w) {
		discard;
	}
	float share = 0.85 * smoothstep(haze_start, haze_end, length(VERTEX));
	ALBEDO = linear_vertex_color(COLOR.rgb) * (1.0 - share);
	EMISSION = haze * share;
	ROUGHNESS = 1.0;
}
