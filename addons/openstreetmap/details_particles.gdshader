shader_type particles;
render_mode keep_data, disable_force, disable_velocity;

uniform float rows = 16;
uniform float spacing = 1.0;
uniform float random = 1.0;
uniform float tile_size = 1.0;
// Nothing grows until the splatmap is ready
uniform sampler2D splatmap : hint_default_black, repeat_disable;
// Heights of the ground at the corners of its cells, which consist of two triangles like in terrain.gd
uniform sampler2D hills : filter_nearest, repeat_disable;
uniform bool has_hills = false;
uniform vec2 start = vec2(0.0, 0.0);
uniform vec4 condition = vec4(0.0, 1.0, 0.0, 0.0);
uniform vec4 condition_mask = vec4(1.0, 1.0, 1.0, 0.0);

// Plants keep this distance to streets, in units
const float STREET_DISTANCE = 1.0;

bool is_near_street(vec2 place) {
	vec2 step = vec2(STREET_DISTANCE, 0.0);
	return max(max(texture(splatmap, (place+step.xy)/tile_size).r, texture(splatmap, (place-step.xy)/tile_size).r), max(texture(splatmap, (place+step.yx)/tile_size).r, texture(splatmap, (place-step.yx)/tile_size).r)) > 0.1;
}

float ground_at(vec2 place) {
	float cells = float(textureSize(hills, 0).x-1);
	vec2 p = clamp(place/tile_size, 0.0, 1.0)*cells;
	ivec2 cell = min(ivec2(p), ivec2(int(cells)-1));
	p -= vec2(cell);
	float a = texelFetch(hills, cell, 0).r;
	float d = texelFetch(hills, cell+ivec2(1, 1), 0).r;
	if (p.x >= p.y) {
		float b = texelFetch(hills, cell+ivec2(1, 0), 0).r;
		return a+p.x*(b-a)+p.y*(d-b);
	}
	float c = texelFetch(hills, cell+ivec2(0, 1), 0).r;
	return a+p.y*(c-a)+p.x*(d-c);
}

vec3 rand3(vec2 x) {
    return fract(cos(vec3(dot(x, vec2(13.9898, 8.141)),
                          dot(x, vec2(3.4562, 17.398)),
                          dot(x, vec2(13.254, 5.867)))) * 43758.5453);
}

void process() {
	// obtain our position based on which particle we're rendering
	vec3 pos = vec3(0.0, 0.0, 0.0);
	pos.z = float(INDEX);
	pos.x = mod(pos.z, rows);
	pos.z = (pos.z - pos.x) / rows;

	// and now apply our spacing
	pos += vec3(start.x, 0.0, start.y);
	pos *= spacing;

	// now center on our particle location but within our spacing
	//pos.x += EMISSION_TRANSFORM[3][0] - mod(EMISSION_TRANSFORM[3][0], spacing);
	//pos.z += EMISSION_TRANSFORM[3][2] - mod(EMISSION_TRANSFORM[3][2], spacing);

	// now add some noise based on our _world_ position
	vec3 noise = rand3(pos.xz);
	pos.x += (noise.x-0.5) * spacing * random;
	pos.z += (noise.y-0.5) * spacing * random;

	// apply our height
	vec4 biome = texture(splatmap, pos.xz/tile_size);
	pos.y = -10.0*dot(abs(biome-condition), condition_mask);

	// Blades that don't belong here have no size, because streets may run below the ground
	bool is_inside = all(greaterThanEqual(pos.xz, vec2(0.0))) && all(lessThan(pos.xz, vec2(tile_size)));
	float size = pos.y > -0.5 && is_inside && !is_near_street(pos.xz) ? 1.0 : 0.0;

	// rotate our transform
	TRANSFORM[0][0] = size * cos(noise.z * 6.28);
	TRANSFORM[0][2] = size * -sin(noise.z * 6.28);
	TRANSFORM[2][0] = size * sin(noise.z * 6.28);
	TRANSFORM[1][1] = size;
	TRANSFORM[2][2] = size * cos(noise.z * 6.28);

	// update our transform to place
	TRANSFORM[3][0] = pos.x;
	TRANSFORM[3][1] = pos.y+(has_hills ? ground_at(pos.xz) : 0.0);
	TRANSFORM[3][2] = pos.z;
}