shader_type spatial;
render_mode cull_disabled;

#include "res://addons/openstreetmap/materials/vertex_color.gdshaderinc"

// UV is a place on the barrier in meters. UV2 has the pattern, which matches the list in barriers.gd, and the height
varying flat float pattern;
varying float top;
varying vec3 paint;

void vertex() {
	paint = COLOR.rgb;
	pattern = UV2.x;
	top = UV2.y;
}

// Returns how much of a pixel is covered by lines of this width that repeat after a distance
float lines(float x, float period, float width, float blur) {
	float gap = abs(fract(x / period + 0.5) - 0.5) * period;
	float part = width / period;
	float sharp = clamp((0.5 * width - gap) / max(blur, 0.0001) + 0.5, 0.0, 1.0);
	return mix(sharp, part, smoothstep(0.35 * period, 0.9 * period, blur));
}

float band(float y, float middle, float width, float blur) {
	return clamp((0.5 * width - abs(y - middle)) / max(blur, 0.0001) + 0.5, 0.0, 1.0) * min(1.0, width / max(blur, 0.0001));
}

float noise(vec2 p) {
	return fract(sin(dot(floor(p), vec2(12.9898, 78.233))) * 43758.5453);
}

// Neighboring pixels keep different shares of a thin line, which looks half transparent without sorting
float threshold(vec2 pixel) {
	return fract(52.9829189 * fract(dot(floor(pixel), vec2(0.06711056, 0.00583715))));
}

void fragment() {
	vec2 p = UV;
	vec2 blur = max(fwidth(UV), vec2(0.0001));
	float wide = max(blur.x, blur.y);
	int kind = int(pattern + 0.5);
	float cover = 1.0;
	vec3 color = paint;
	if (kind == 1) {
		cover = max(max(lines(p.x + p.y, 0.09, 0.008, wide), lines(p.x - p.y, 0.09, 0.008, wide)), max(lines(p.x, 3.0, 0.06, blur.x), band(p.y, top - 0.03, 0.05, blur.y)));
	} else if (kind == 2) {
		cover = max(max(lines(p.x, 0.13, 0.022, blur.x), lines(p.x, 2.6, 0.08, blur.x)), max(band(p.y, top - 0.08, 0.05, blur.y), band(p.y, 0.2, 0.05, blur.y)));
	} else if (kind == 3) {
		color *= 0.9 + 0.16 * noise(vec2(p.x / 0.14, 3.0)) - 0.35 * lines(p.x, 0.14, 0.012, blur.x);
	} else if (kind == 4) {
		float row = floor(p.y / 0.085);
		float mortar = max(lines(p.y, 0.085, 0.012, blur.y), lines(p.x + 0.11 * mod(row, 2.0), 0.22, 0.012, blur.x));
		color = mix(color * (0.88 + 0.24 * noise(vec2((p.x + 0.11 * mod(row, 2.0)) / 0.22 + 0.5, row))), vec3(0.66, 0.63, 0.58), 0.8 * mortar);
	} else if (kind == 5) {
		float row = floor(p.y / 0.26);
		float joint = max(lines(p.y, 0.26, 0.03, blur.y), lines(p.x + 0.23 * row, 0.46, 0.03, blur.x));
		color *= (0.8 + 0.35 * noise(vec2((p.x + 0.23 * row) / 0.46 + 0.5, row))) * (1.0 - 0.45 * joint);
	} else if (kind == 6) {
		color *= 0.75 + 0.5 * mix(noise(p / 0.09), 0.5, smoothstep(0.05, 0.15, wide));
	} else if (kind == 7) {
		cover = max(band(p.y, 0.58, 0.32, blur.y), lines(p.x, 2.0, 0.12, blur.x) * step(p.y, 0.72));
		color *= 1.0 - 0.25 * band(p.y, 0.58, 0.07, blur.y);
	} else if (kind == 8) {
		cover = max(lines(p.x, 2.5, 0.09, blur.x), max(band(p.y, top - 0.08, 0.05, blur.y), band(p.y, 0.5 * top, 0.05, blur.y)));
	} else if (kind == 9) {
		cover = max(lines(p.x, 0.16, 0.09, blur.x) * step(p.y, top - 0.5 * abs(fract(p.x / 0.16 + 0.5) - 0.5) * 0.3), max(band(p.y, 0.25 * top, 0.08, blur.y), band(p.y, 0.75 * top, 0.08, blur.y)));
	} else {
		color *= 0.94 + 0.1 * mix(noise(p / 0.4), 0.5, smoothstep(0.1, 0.6, wide));
	}
	if (cover < 0.99 && cover <= threshold(FRAGCOORD.xy)) {
		discard;
	}
	ALBEDO = linear_vertex_color(color);
	NORMAL = FRONT_FACING ? NORMAL : -NORMAL;
	ROUGHNESS = 0.9;
}
