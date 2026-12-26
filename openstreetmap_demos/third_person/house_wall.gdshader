shader_type spatial;
render_mode blend_mix,depth_draw_opaque,cull_back,diffuse_burley,specular_schlick_ggx;

#include "res://addons/openstreetmap/materials/building_tint.gdshaderinc"

uniform vec4 albedo : source_color;
uniform sampler2D texture_albedo : source_color;
uniform float specular;
uniform float metallic;
uniform float roughness : hint_range(0,1);
uniform sampler2D texture_detail_albedo : source_color;
// Set this to the average linear brightness of the detail texture so that OSM colors keep their brightness
uniform float detail_brightness : hint_range(0.05, 1.0) = 1.0;

float rand(vec2 x) {
    return fract(cos(dot(x, vec2(13.9898, 8.141))) * 43758.5453);
}

void fragment() {
	float r = rand(floor(vec2(UV.x, UV2.y)));
	vec2 uv = vec2(floor(UV.x)+clamp((fract(UV.x)-(1.0-1.0/UV.y)*0.5)*UV.y, 0.0, 1.0), UV2.y);
	vec2 base_uv = 0.5*(uv + vec2(floor(r*2.0), floor(mod(r*4.0, 2.0))));
	vec2 base_uv2 = UV2;
	vec4 albedo_tex = texture(texture_albedo, base_uv);
	SPECULAR = specular;
	vec4 detail = texture(texture_detail_albedo, base_uv2);
	float wall_metallic = metallic;
	float wall_roughness = roughness;
	// One level is 3 meters high in UV2
	detail.rgb = building_surface(detail.rgb, COLOR, detail_brightness, UV2 * vec2(1.4, 3.0), wall_metallic, wall_roughness);
	if (building_material(COLOR) == GLASS) {
		// Glass walls don't need windows
		albedo_tex.a = 0.0;
	}
	METALLIC = mix(wall_metallic, metallic, albedo_tex.a);
	ROUGHNESS = mix(wall_roughness, roughness, albedo_tex.a);
	ALBEDO.rgb = mix(detail.rgb,albedo.rgb * albedo_tex.rgb,albedo_tex.a);
}
