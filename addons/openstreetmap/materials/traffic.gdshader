shader_type spatial;

#include "res://addons/openstreetmap/materials/vertex_color.gdshaderinc"

// Tints for car paint and clothes, and traffic.gd picks them by their number
const vec3 TINTS[16] = vec3[](
	vec3(0.88, 0.88, 0.87), vec3(0.07, 0.07, 0.08), vec3(0.62, 0.64, 0.66), vec3(0.3, 0.32, 0.34),
	vec3(0.55, 0.07, 0.07), vec3(0.08, 0.19, 0.42), vec3(0.14, 0.27, 0.2), vec3(0.72, 0.68, 0.58),
	vec3(0.8, 0.45, 0.12), vec3(0.85, 0.72, 0.2), vec3(0.45, 0.2, 0.42), vec3(0.18, 0.45, 0.62),
	vec3(0.16, 0.2, 0.32), vec3(0.42, 0.33, 0.24), vec3(0.6, 0.32, 0.32), vec3(0.4, 0.5, 0.32));
const vec3 SKINS[4] = vec3[](vec3(0.87, 0.67, 0.55), vec3(0.72, 0.5, 0.36), vec3(0.5, 0.33, 0.22), vec3(0.3, 0.19, 0.13));

uniform float pedal_radius = 0.16;
varying flat vec3 tint;
varying flat float glow;
varying flat float shine;

// INSTANCE_CUSTOM is the step of the walk from 0 to 1, both tints, and the skin of people or the brake light of cars
void vertex() {
	float step_angle = 6.2832 * INSTANCE_CUSTOM.x;
	if (UV.x > 2.5) {
		// Wheels turn three times for every turn of the pedals
		float angle = -3.0 * step_angle;
		vec2 hub = vec2(0.34, UV2.x);
		mat2 turn = mat2(vec2(cos(angle), sin(angle)), vec2(-sin(angle), cos(angle)));
		VERTEX.yz = turn * (VERTEX.yz - hub) + hub;
		NORMAL.yz = turn * NORMAL.yz;
	} else if (UV.x > 1.5) {
		float angle = step_angle + UV2.y;
		VERTEX += UV.y * pedal_radius * vec3(0.0, cos(angle), -sin(angle));
	} else if (UV.x > 0.5) {
		float angle = UV.y * sin(step_angle);
		mat2 turn = mat2(vec2(cos(angle), sin(angle)), vec2(-sin(angle), cos(angle)));
		VERTEX.yz = turn * (VERTEX.yz - vec2(UV2.x, 0.0)) + vec2(UV2.x, 0.0);
		NORMAL.yz = turn * NORMAL.yz;
	}
	tint = COLOR.rgb;
	glow = 0.0;
	shine = 0.0;
	if (COLOR.a < 0.3) {
		glow = INSTANCE_CUSTOM.w;
	} else if (COLOR.a < 0.5) {
		tint = SKINS[int(INSTANCE_CUSTOM.w + 0.5) % 4];
	} else if (COLOR.a < 0.7) {
		tint = TINTS[int(INSTANCE_CUSTOM.z + 0.5) % 16];
	} else if (COLOR.a < 0.9) {
		tint = TINTS[int(INSTANCE_CUSTOM.y + 0.5) % 16];
		shine = INSTANCE_CUSTOM.z < -0.5 ? 1.0 : 0.0;
	} else if (INSTANCE_CUSTOM.z < -0.5) {
		shine = 1.0;
	}
}

void fragment() {
	vec3 color = linear_vertex_color(tint);
	ALBEDO = color;
	ROUGHNESS = mix(0.85, 0.35, shine);
	EMISSION = glow * 2.0 * vec3(1.0, 0.05, 0.03);
}
