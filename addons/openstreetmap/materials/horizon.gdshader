shader_type spatial;
render_mode cull_back, diffuse_lambert, specular_disabled;

#include "res://addons/openstreetmap/materials/vertex_color.gdshaderinc"

// The place of the square of tiles in the scene, as west, north, east and south. The simple ground hides below those with a bit in drawn, which has a number for every row
uniform vec4 tiles = vec4(0.0);
uniform int columns = 0;
uniform int drawn[9];
// The simple ground reaches this far under the edges of drawn tiles
const float OVERLAP = 6.0;
// Pictures of the ground from above, and their place in the scene as west, north, width and height. The vertex alpha tells where they count
uniform sampler2D ground : source_color, repeat_disable, filter_linear_mipmap_anisotropic;
uniform vec4 picture_area = vec4(0.0, 0.0, 1.0, 1.0);
// Beyond the pictures their edges go on without details, at this mipmap level
const float EDGE_LEVEL = 5.0;
// Distant ground fades into this color, which should be the one of the sky
uniform vec3 haze : source_color = vec3(0.557, 0.824, 0.91);
uniform float haze_start = 800.0;
uniform float haze_end = 5000.0;

varying vec3 place;

bool is_drawn(vec2 p) {
	ivec2 cell = ivec2(floor((p - tiles.xy) / (tiles.zw - tiles.xy) * float(columns)));
	return cell.x >= 0 && cell.y >= 0 && cell.x < columns && cell.y < columns && (drawn[cell.y] >> cell.x & 1) == 1;
}

void vertex() {
	place = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	if (is_drawn(place.xz - OVERLAP) && is_drawn(place.xz + OVERLAP) && is_drawn(place.xz + vec2(OVERLAP, -OVERLAP)) && is_drawn(place.xz + vec2(-OVERLAP, OVERLAP))) {
		discard;
	}
	float share = 0.85 * smoothstep(haze_start, haze_end, length(VERTEX));
	vec2 at = (place.xz - picture_area.xy) / picture_area.zw;
	vec2 inside = clamp(at, vec2(0.0), vec2(1.0));
	vec3 details = texture(ground, inside).rgb;
	vec3 picture = at == inside ? details : textureLod(ground, inside, EDGE_LEVEL).rgb;
	ALBEDO = mix(linear_vertex_color(COLOR.rgb), picture, COLOR.a) * (1.0 - share);
	EMISSION = haze * share;
	ROUGHNESS = 1.0;
}
