shader_type spatial;
render_mode specular_disabled;

#include "res://addons/openstreetmap/materials/vertex_color.gdshaderinc"

// The color of an instance is that of its leaves, and UV.x is one on the trunk
const vec3 BARK = vec3(0.29, 0.21, 0.15);
varying flat vec3 paint;

void vertex() {
	paint = UV.x > 0.5 ? BARK : COLOR.rgb;
}

void fragment() {
	ALBEDO = linear_vertex_color(paint);
	ROUGHNESS = 1.0;
}
