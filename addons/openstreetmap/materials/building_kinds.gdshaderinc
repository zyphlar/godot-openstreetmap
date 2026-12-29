// Draws windows and structures for the kinds of buildings in building_kinds.gd, all sizes are in meters
const int HOUSE = 1;
const int CHURCH = 2;
const int RETAIL = 3;
const int OFFICE = 4;
const int GOVERNMENT = 5;
const int PARKING = 6;
const int HOSPITAL = 7;
const int STATION = 8;
const int TERMINAL = 9;

// Returns one inside of a rectangle with edges that stay smooth in the distance
float kind_box(vec2 p, vec2 low, vec2 high, vec2 blur) {
	vec2 inside = smoothstep(low - 0.5 * blur, low + 0.5 * blur, p) * (1.0 - smoothstep(high - 0.5 * blur, high + 0.5 * blur, p));
	return inside.x * inside.y;
}

// Pass the position in a bay from its left edge and the height above the bottom of the wall, and bay is the width of one
// Changes the wall color and returns how much of the pixel is glass, with the pane coordinates in pane
float building_kind(int kind, vec2 p, float bay, float wall_height, float level_height, bool is_base, float seed, vec2 blur, inout vec3 color, out vec2 pane) {
	float level = floor(p.y / level_height);
	float y = p.y - level * level_height;
	bool is_ground = is_base && level < 0.5;
	bool is_top = p.y > wall_height - 0.35;
	float x = p.x - 0.5 * bay;
	vec2 q = vec2(x, y);
	pane = vec2(p.x / bay, y / level_height);
	if (kind == HOUSE) {
		float frame = kind_box(q, vec2(-0.68, 0.85), vec2(0.68, 2.25), blur);
		float glass = kind_box(q, vec2(-0.56, 0.97), vec2(0.56, 2.13), blur);
		glass *= 1.0 - kind_box(q, vec2(-0.03, 0.8), vec2(0.03, 2.3), blur);
		glass *= 1.0 - kind_box(q, vec2(-0.7, 1.52), vec2(0.7, 1.58), blur);
		color = mix(color, vec3(0.82), max(frame, p.y > wall_height - 0.2 ? 1.0 : 0.0));
		if (is_ground && p.y < 0.3) {
			color = vec3(0.32, 0.31, 0.3);
		}
		return glass;
	} else if (kind == CHURCH) {
		// Arched windows reach across all levels
		float top = max(2.2, min(wall_height - 1.4, 7.0));
		float low = min(1.3, 0.4 * top);
		float height = max(p.y - top, 0.0);
		float edge = length(vec2(x, height));
		float soft = max(blur.x, blur.y);
		float is_above = smoothstep(low - 0.5 * blur.y, low + 0.5 * blur.y, p.y);
		float frame = (1.0 - smoothstep(0.75 - soft, 0.75 + soft, edge)) * smoothstep(low - 0.18 - 0.5 * blur.y, low - 0.18 + 0.5 * blur.y, p.y);
		float glass = (1.0 - smoothstep(0.55 - soft, 0.55 + soft, edge)) * is_above;
		if (wall_height < 2.5) {
			return 0.0;
		}
		color = mix(color, vec3(0.62, 0.58, 0.5), frame);
		// Leaded panes in a few muted colors
		vec2 cell = floor(vec2(x, p.y) / 0.275);
		float random = fract(sin(dot(cell, vec2(12.9898, 78.233)) + seed) * 43758.5453);
		vec3 stained = random < 0.35 ? vec3(0.03, 0.08, 0.3) : random < 0.6 ? vec3(0.3, 0.04, 0.05) : random < 0.8 ? vec3(0.4, 0.27, 0.05) : vec3(0.04, 0.2, 0.1);
		vec2 lead = abs(fract(vec2(x, p.y) / 0.275) - 0.5);
		stained *= 1.0 - 0.8 * smoothstep(0.44, 0.48, max(lead.x, lead.y)) * clamp(1.5 - 8.0 * soft, 0.0, 1.0);
		color = mix(color, stained, glass);
		return 0.0;
	} else if (kind == RETAIL && is_ground) {
		float half_bay = 0.5 * bay - 0.12;
		float glass = kind_box(q, vec2(-half_bay, 0.45), vec2(half_bay, 2.2), blur);
		glass *= 1.0 - kind_box(vec2(abs(x), y), vec2(0.5 * half_bay - 0.03, 0.0), vec2(0.5 * half_bay + 0.03, 2.3), blur);
		if (y < 2.25) {
			color = mix(color * 0.55, vec3(0.1), y > 0.4 ? 1.0 : 0.0);
		} else if (y < 2.85) {
			// The sign band has one color for the whole shop
			float hue = fract(seed * 0.618);
			color = hue < 0.25 ? vec3(0.03, 0.12, 0.2) : hue < 0.5 ? vec3(0.05, 0.15, 0.08) : hue < 0.75 ? vec3(0.28, 0.2, 0.08) : vec3(0.16, 0.05, 0.05);
		}
		return glass;
	} else if (kind == OFFICE) {
		float glass = kind_box(q, vec2(-0.5 * bay + 0.04, is_ground ? 0.3 : 0.9), vec2(0.5 * bay - 0.04, 2.55), blur);
		color = mix(color, vec3(0.13), kind_box(q, vec2(-bay, is_ground ? 0.22 : 0.82), vec2(bay, 2.63), blur));
		return is_top ? 0.0 : glass;
	} else if (kind == GOVERNMENT) {
		float glass = kind_box(q, vec2(-0.6, 0.7), vec2(0.6, 2.5), blur);
		glass *= 1.0 - kind_box(vec2(abs(x), y), vec2(-0.03, 0.0), vec2(0.03, 2.6), blur);
		float frame = kind_box(q, vec2(-0.78, 0.55), vec2(0.78, 2.72), blur);
		color = mix(color, vec3(0.66, 0.63, 0.55), frame);
		// Pilasters stand between the bays, from the base to the cornice
		float side = 0.5 * bay - abs(x);
		float column = 1.0 - smoothstep(0.32 - 0.5 * blur.x, 0.32 + 0.5 * blur.x, side);
		float shade = smoothstep(0.32, 0.36, side) * (1.0 - smoothstep(0.36, 0.5, side));
		color = mix(color * (1.0 - 0.6 * shade), vec3(0.7, 0.67, 0.59), column);
		if (p.y > wall_height - 0.6) {
			color *= p.y > wall_height - 0.45 ? 1.15 : 0.6;
			return 0.0;
		}
		if (is_base && p.y < 0.5) {
			color *= 0.7;
			return 0.0;
		}
		return glass;
	} else if (kind == PARKING) {
		// Open decks above a parapet, and the roof has a parapet as well
		float opening = kind_box(vec2(abs(x), y), vec2(-1.0, is_ground ? 0.15 : 1.05), vec2(0.5 * bay - 0.25, level_height - 0.3), blur);
		opening *= p.y > wall_height - 0.3 ? 0.0 : 1.0;
		float depth = smoothstep(0.0, level_height, y);
		vec3 inside = mix(vec3(0.05), vec3(0.015), depth);
		// Ceiling lamps shine between the columns
		inside += vec3(0.7, 0.65, 0.5) * kind_box(q, vec2(-0.5, level_height - 0.62), vec2(0.5, level_height - 0.52), blur);
		color = mix(color, inside, opening);
		return 0.0;
	}
	if (kind == HOSPITAL) {
		// Pairs of windows in dark bands, and a blue line below the roof
		float glass = kind_box(vec2(abs(x), y), vec2(0.06, 0.95), vec2(0.5 * bay - 0.3, 2.35), blur);
		color = mix(color, vec3(0.2, 0.24, 0.27), kind_box(q, vec2(-bay, 0.88), vec2(bay, 2.42), blur) * 0.75);
		if (is_top) {
			color = vec3(0.03, 0.12, 0.3);
			return 0.0;
		}
		return glass;
	} else if (kind == STATION) {
		// Tall arches on the ground floor and small windows above them
		float top = is_ground ? 2.1 : 1.9;
		float half_width = is_ground ? 1.3 : 0.62;
		float low = is_ground ? 0.25 : 0.8;
		float edge = is_ground ? length(vec2(x, max(y - top + 0.55, 0.0) * 1.6)) : abs(x);
		float soft = max(blur.x, blur.y);
		float inside = kind_box(q, vec2(-3.0, low), vec2(3.0, is_ground ? 2.6 : 2.3), blur);
		float glass = (1.0 - smoothstep(half_width - soft, half_width + soft, edge)) * inside;
		float frame = (1.0 - smoothstep(half_width + 0.18 - soft, half_width + 0.18 + soft, edge)) * kind_box(q, vec2(-3.0, low - 0.12), vec2(3.0, is_ground ? 2.72 : 2.42), blur);
		color = mix(color, vec3(0.62, 0.57, 0.47), max(frame, is_top ? 1.0 : 0.0));
		glass *= 1.0 - kind_box(vec2(abs(x), y), vec2(half_width * 0.36 - 0.03, 0.0), vec2(half_width * 0.36 + 0.03, 3.0), blur);
		return is_top ? 0.0 : glass;
	} else if (kind == TERMINAL) {
		// Glass from the floor to the roof between thin posts
		float glass = kind_box(q, vec2(-0.5 * bay + 0.06, 0.12), vec2(0.5 * bay - 0.06, 2.75), blur);
		color = mix(color, vec3(0.16), kind_box(q, vec2(-bay, 0.05), vec2(bay, 2.82), blur));
		return p.y > wall_height - 0.6 ? 0.0 : glass;
	}
	// Everything above a shop
	float glass = kind_box(q, vec2(-0.7, 0.8), vec2(0.7, 2.3), blur);
	color = mix(color, vec3(0.2), kind_box(q, vec2(-0.8, 0.7), vec2(0.8, 2.4), blur));
	return is_top ? 0.0 : glass * (1.0 - kind_box(q, vec2(-0.03, 0.7), vec2(0.03, 2.4), blur));
}
