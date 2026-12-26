// The vertex alpha is zero without a color, and otherwise it tells the kind of material in steps of 5/255 below one, in the order of osm.MATERIAL_KINDS
const int BRICK = 1;
const int STONE = 2;
const int WOOD = 3;
const int METAL = 4;
const int GLASS = 5;
const int CONCRETE = 6;
const int SMOOTH = 7;
const int TILES = 8;
const int PLANTS = 9;

int building_material(vec4 vertex_color) {
	return vertex_color.a < 0.5 ? 0 : int(round((1.0 - vertex_color.a) * 51.0));
}

vec3 building_color(vec4 vertex_color) {
	return mix(pow((vertex_color.rgb + vec3(0.055)) / 1.055, vec3(2.4)), vertex_color.rgb / 12.92, lessThan(vertex_color.rgb, vec3(0.04045)));
}

// Recolors a texture with a building color from the mesh, and returns it unchanged where the vertex alpha is zero
vec3 building_tint(vec3 texture_color, vec4 vertex_color, float texture_brightness) {
	float shade = dot(texture_color, vec3(0.2126, 0.7152, 0.0722)) / texture_brightness;
	return mix(texture_color, building_color(vertex_color) * shade, step(0.5, vertex_color.a));
}

float building_noise(vec2 cell) {
	return fract(sin(dot(cell, vec2(12.9898, 78.233))) * 43758.5453);
}

// Returns how much of a pixel is joint and a random number for the block it belongs to, and both fade out in the distance
vec2 building_blocks(vec2 meters, vec2 size, float joint, float shift) {
	vec2 cell = meters / size;
	cell.x += shift * mod(floor(cell.y), 2.0);
	vec2 blur = fwidth(meters / size) + 0.0001;
	vec2 width = vec2(joint) / size;
	vec2 edge = 0.5 - abs(fract(cell) - 0.5);
	vec2 line = (1.0 - smoothstep(0.5 * width, 0.5 * width + blur, edge)) * clamp(width / blur, 0.0, 1.0);
	float detail = clamp(1.5 - max(blur.x, blur.y), 0.0, 1.0);
	return vec2(max(line.x, line.y), mix(0.5, building_noise(floor(cell)), detail));
}

// Draws the mapped material at a position in meters on the surface, and falls back to the tinted texture
vec3 building_surface(vec3 texture_color, vec4 vertex_color, float texture_brightness, vec2 meters, inout float metallic, inout float roughness) {
	int material = building_material(vertex_color);
	if (material == 0) {
		return building_tint(texture_color, vertex_color, texture_brightness);
	}
	vec3 color = building_color(vertex_color);
	metallic = 0.0;
	roughness = 0.9;
	if (material == BRICK) {
		vec2 brick = building_blocks(meters, vec2(0.36, 0.13), 0.02, 0.5);
		return mix(color * (0.75 + 0.5 * brick.y), vec3(0.42, 0.39, 0.35), brick.x * 0.8);
	} else if (material == STONE) {
		vec2 block = building_blocks(meters, vec2(0.95, 0.48), 0.03, 0.5);
		return color * (0.8 + 0.35 * block.y) * (1.0 - 0.55 * block.x);
	} else if (material == WOOD) {
		vec2 board = building_blocks(meters, vec2(3.7, 0.22), 0.03, 0.37);
		return color * (0.8 + 0.35 * board.y) * (1.0 - 0.6 * board.x);
	} else if (material == METAL) {
		metallic = 0.6;
		roughness = 0.4;
		float blur = clamp(1.5 - 3.0 * fwidth(meters.x / 0.3), 0.0, 1.0);
		return color * (1.0 + 0.35 * blur * sin(meters.x / 0.3 * 6.2832));
	} else if (material == GLASS) {
		metallic = 0.5;
		roughness = 0.08;
		vec2 pane = building_blocks(meters, vec2(1.5, 1.5), 0.08, 0.0);
		return mix(color * (0.45 + 0.35 * pane.y), vec3(0.12), pane.x);
	} else if (material == CONCRETE) {
		vec2 panel = building_blocks(meters, vec2(3.0, 1.5), 0.03, 0.0);
		return color * (0.92 + 0.14 * panel.y) * (1.0 - 0.4 * panel.x);
	} else if (material == SMOOTH) {
		roughness = 0.6;
		return color;
	} else if (material == TILES) {
		vec2 tile = building_blocks(meters, vec2(0.3, 0.32), 0.03, 0.5);
		return color * (0.75 + 0.45 * tile.y) * (1.0 - 0.55 * tile.x);
	}
	vec2 leaf = building_blocks(meters, vec2(0.17, 0.13), 0.02, 0.5);
	return color * (0.55 + 0.9 * leaf.y);
}
