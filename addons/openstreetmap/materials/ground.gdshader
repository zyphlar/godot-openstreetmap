shader_type spatial;
render_mode cull_disabled;

// Tiles look like dirt until their splatmap is ready
uniform sampler2D splatmap : repeat_disable, hint_default_black;
uniform sampler2D grass_albedo : source_color;
// Lower values give a darker lawn, for each of the three colors
uniform vec3 grass_tint = vec3(1.0);
uniform float grassres = 1.0;
uniform sampler2D road_albedo : source_color;
uniform sampler2D road_nm : hint_normal;
uniform float roadres  = 1.0;
uniform sampler2D dirt_albedo : source_color;
uniform float dirtres  = 1.0;
uniform sampler2D water_albedo : source_color;
uniform float waterres = 1.0;
uniform vec2 water_movement = vec2(0.0, 0.0);

varying vec2 grass_uv;
varying vec2 dirt_uv;
varying vec2 road_uv;
varying vec2 water_uv;

void vertex() {
	dirt_uv = UV*dirtres;
	grass_uv = UV*grassres;
	road_uv = UV*roadres;
	water_uv = UV*waterres+mod(TIME*water_movement, vec2(1.0, 1.0));
}

void fragment() {
	vec3 splat = texture(splatmap, UV).rgb;

	// Lawns are slightly darker in the splatmap than wild grass, and both cover the ground completely
	float grassval = min(splat.g / 0.85, 1.0);
	float roadval = splat.r;
	float waterval = splat.b;
	float dirtval = max(0.0, 1.0-grassval-roadval-waterval);

	vec4 dirtcol = dirtval * texture(dirt_albedo, dirt_uv);
	vec4 grasscol = grassval * texture(grass_albedo, dirt_uv) * vec4(grass_tint, 1.0);
	vec4 roadcol = roadval * texture(road_albedo, road_uv);
	vec4 watercol = waterval * texture(water_albedo, water_uv);

	vec3 color = (grasscol+roadcol+dirtcol+watercol).rgb;

	ALBEDO = color;
	NORMAL_MAP = mix(vec3(0.5, 0.5, 1.0), texture(road_nm, road_uv).rgb, roadval);
	ROUGHNESS = 1.0-waterval;
	METALLIC = 0.0;
	SPECULAR = 0.5;
}