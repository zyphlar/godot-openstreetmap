shader_type spatial;
// Browsers with fingerprinting protection only offer 8 textures and 8 varyings, and Godot needs most of them itself
render_mode blend_mix,depth_draw_opaque,cull_back,diffuse_lambert_wrap,specular_schlick_ggx;

#include "res://addons/openstreetmap/materials/building_tint.gdshaderinc"
#include "res://addons/openstreetmap/materials/building_kinds.gdshaderinc"

uniform vec4 albedo : source_color;
uniform sampler2D texture_albedo : source_color;
uniform float specular;
uniform float metallic;
uniform float roughness : hint_range(0,1);
uniform float point_size : hint_range(0,128);
uniform sampler2D texture_roughness : hint_default_white;
uniform vec4 roughness_texture_channel;
uniform sampler2D texture_normal : hint_normal;
uniform float normal_scale : hint_range(-16,16);
uniform sampler2D texture_detail_albedo : source_color;
uniform sampler2D texture_detail_normal : hint_normal;
// Set this to the average linear brightness of the detail texture so that OSM colors keep their brightness
uniform float detail_brightness : hint_range(0.05, 1.0) = 1.0;
uniform vec3 uv1_scale;
uniform vec3 uv1_offset;
uniform vec3 uv2_scale;
uniform vec3 uv2_offset;
uniform sampler2D interior_tex : source_color;
// The widths of the bays from buildings.gd in meters
const float bay_widths[10] = float[](2.8, 3.2, 3.9, 3.5, 1.55, 3.5, 6.0, 2.5, 3.5, 2.1);

varying vec2 kind_levels;

vec3 hsv_to_rgb(vec3 c) {
	vec4 K = vec4(1.0, 2.0 / 3.0, 1.0 / 3.0, 3.0);
	vec3 p = abs(fract(c.xxx + K.xyz) * 6.0 - K.www);
	return c.z * mix(K.xxx, clamp(p - K.xxx, 0.0, 1.0), c.y);
}

// Pass the direction from the camera in oI, measured along the wall, down and out of it
vec2 interior_uv(vec2 uv, vec3 rand, vec3 oI) {
	//calculate wall locations
	vec3 walls = step(vec3(0.0), oI);

	//how much of the ray is needed to get from the oE to each of the walls
	vec3 noE = vec3(uv, 1.0);
	vec3 rayFractions = (walls - noE) / oI;

	//texture-coordinates of intersections
	vec2 intersectionXY = (noE + rayFractions.z * oI).xy;
	vec2 intersectionXZ = (noE + rayFractions.y * oI).xz;
	vec2 intersectionZY = (noE + rayFractions.x * oI).zy;

	vec2 floorUV = intersectionXZ+vec2(4.0, floor(rand.x*5.0));
	vec2 ceilingUV = intersectionXZ+vec2(3.0, floor(rand.y*5.0));
	vec2 verticalUV = mix(ceilingUV, floorUV, step(0.0, oI.y));
	vec2 wall1UV = vec2(1.0, mod(floor((rand.z+rand.y)*10.0), 5.0))+vec2(-1.0, 1.0)*intersectionZY;
	vec2 wall2UV = intersectionXY+vec2(1.0, mod(floor((rand.z+rand.x)*5.0), 5.0));
	vec2 wall3UV = intersectionZY+vec2(2.0, floor(rand.z*5.0));
	vec2 horizontalUV = mix(wall1UV, wall3UV, step(0.0, oI.x));

	// intersect walls
	float xVSz = step(rayFractions.x, rayFractions.z);
	vec2 iuv = mix(wall2UV, horizontalUV, xVSz);
	float rayFraction_xVSz = mix(rayFractions.z, rayFractions.x, xVSz);
	float xzVSy = step(rayFraction_xVSz, rayFractions.y);

	return mix(verticalUV, iuv, xzVSy)/5.0;
}

void vertex() {
	kind_levels = CUSTOM0.xy;
	UV=UV*uv1_scale.xy+uv1_offset.xy;
	UV2=UV2*uv2_scale.xy+uv2_offset.xy;
}

vec3 rand3(vec2 x) {
    return fract(cos(vec3(dot(x, vec2(13.9898, 8.141)),
                          dot(x, vec2(3.4562, 17.398)),
                          dot(x, vec2(13.254, 5.867)))) * 43758.5453);
}

void fragment() {
	vec3 oI = vec3(dot(TANGENT, VERTEX), -dot(BINORMAL, VERTEX), dot(NORMAL, VERTEX));
	vec2 base_uv = vec2(floor(UV.x)+clamp((fract(UV.x)-(1.0-1.0/UV.y)*0.5)*UV.y, 0.0, 1.0), UV2.y);
	vec2 base_uv2 = UV2;
	vec4 albedo_tex = texture(texture_albedo,base_uv);
	int material = building_material(COLOR);
	int kind = int(round(abs(kind_levels.x)));
	if (material == GLASS || kind > 0) {
		// Glass walls don't need windows
		albedo_tex.a = 0.0;
	}
	ALBEDO = albedo.rgb * albedo_tex.rgb;
	METALLIC = metallic;
	float roughness_tex = dot(texture(texture_roughness,base_uv),roughness_texture_channel);
	ROUGHNESS = roughness_tex * roughness;
	SPECULAR = specular;
	vec4 detail_tex = texture(texture_detail_albedo,base_uv2);
	float wall_metallic = METALLIC;
	float wall_roughness = ROUGHNESS;
	// One level is 3 meters high in UV2
	detail_tex.rgb = building_surface(detail_tex.rgb, COLOR, detail_brightness, UV2 * vec2(1.4, 3.0), wall_metallic, wall_roughness);
	vec4 detail_norm_tex = material == 0 ? texture(texture_detail_normal,base_uv2) : vec4(0.5, 0.5, 1.0, 1.0);
	vec3 detail = mix(ALBEDO.rgb,detail_tex.rgb,detail_tex.a);
	NORMAL_MAP = mix(texture(texture_normal,base_uv).rgb,detail_norm_tex.rgb,1.0-albedo_tex.a);
	NORMAL_MAP_DEPTH = normal_scale;
	ALBEDO.rgb = mix(ALBEDO.rgb,detail,1.0-albedo_tex.a);
	vec3 rand = rand3(floor(UV));
	vec4 interior = texture(interior_tex, interior_uv(fract(base_uv), rand, oI)).rgba;
	interior.xyz = mix(hsv_to_rgb(vec3(dot(rand, vec3(2.0)), 0.3, 0.95)), interior.xyz, interior.a);
	EMISSION = 0.5*(1.0-ROUGHNESS)*interior.rgb*(material == GLASS ? 0.0 : 1.0);
	METALLIC = mix(wall_metallic, METALLIC, albedo_tex.a);
	ROUGHNESS = mix(wall_roughness, ROUGHNESS, albedo_tex.a);
	if (kind > 0 && material != GLASS) {
		// Levels are 3 meters high here like in the wall materials
		float bay = bay_widths[kind] * UV.y;
		vec2 meters = vec2(fract(UV.x) * bay, (kind_levels.y - UV2.y) * 3.0);
		vec2 blur = vec2(fwidth(UV.x) * bay, fwidth(UV2.y) * 3.0) + 0.001;
		vec2 pane;
		vec3 wall = ALBEDO;
		float glass = building_kind(kind, meters, bay, kind_levels.y * 3.0, 3.0, kind_levels.x > 0.0, dot(round(COLOR.rgb * 255.0), vec3(0.37, 0.61, 0.13)), blur, wall, pane);
		// Rooms differ between levels
		rand = rand3(vec2(floor(UV.x), floor(meters.y / 3.0) + 7.0));
		vec4 room = texture(interior_tex, interior_uv(fract(pane), rand, oI));
		vec3 room_color = mix(hsv_to_rgb(vec3(dot(rand, vec3(2.0)), 0.3, 0.95)), room.rgb, room.a);
		ALBEDO = mix(wall, vec3(0.03, 0.04, 0.05), glass);
		EMISSION = 0.22 * glass * room_color * step(0.35, rand.y);
		METALLIC = mix(METALLIC, 0.4, glass);
		ROUGHNESS = mix(ROUGHNESS, 0.08, glass);
	}
}
