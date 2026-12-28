shader_type spatial;

#include "res://addons/openstreetmap/materials/vertex_color.gdshaderinc"

// UV is the place on the track bed in meters, across and along, and the vertex alpha is 1 for rails. UV2.x sorts surfaces that lie on each other
uniform sampler2D noise : repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec3 sleeper_color : source_color = vec3(0.3, 0.26, 0.22);
uniform float sleeper_distance = 0.65;
uniform float sleeper_length = 2.5;
varying vec3 world_position;
const float LAYER_SORTING = 0.25;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 camera = (inverse(MODELVIEW_MATRIX) * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	VERTEX = mix(VERTEX, camera, LAYER_SORTING * clamp(UV2.x, 0.0, 0.05));
}

void fragment() {
	float fine = texture(noise, world_position.xz * 0.6).r;
	vec3 color = linear_vertex_color(COLOR.rgb);
	if (COLOR.a > 0.5) {
		ALBEDO = color * (0.85 + 0.3 * fine);
		METALLIC = 0.6;
		ROUGHNESS = 0.4;
	} else {
		float along = UV.y / sleeper_distance;
		float blur = fwidth(along) + 0.0001;
		float sleeper = 1.0 - smoothstep(0.19 - 0.5 * blur, 0.19 + 0.5 * blur, abs(fract(along) - 0.5));
		// Sleepers blend with the gravel where they get too small to see
		sleeper = mix(sleeper, 0.38, clamp(blur - 0.5, 0.0, 1.0)) * step(abs(UV.x), 0.5 * sleeper_length);
		ALBEDO = mix(color * (0.55 + 0.9 * fine), sleeper_color * (0.8 + 0.4 * fine), sleeper);
		ROUGHNESS = 0.95;
		SPECULAR = 0.2;
	}
}
