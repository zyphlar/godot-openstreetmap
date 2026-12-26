shader_type spatial;
render_mode cull_disabled;

#include "res://addons/openstreetmap/materials/building_tint.gdshaderinc"

uniform vec4 albedo : source_color = vec4(1.0);
uniform sampler2D texture_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
// Set this to the average linear brightness of the texture so that OSM colors keep their brightness
uniform float texture_brightness : hint_range(0.05, 1.0) = 1.0;
// Roofs without an OSM color use this, and zero alpha keeps the texture as it is
uniform vec4 default_color = vec4(1.0, 1.0, 1.0, 0.0);
uniform float metallic : hint_range(0.0, 1.0) = 0.0;
uniform float roughness : hint_range(0.0, 1.0) = 0.9;
uniform float uv_scale = 1.0;

void fragment() {
	vec3 base = texture(texture_albedo, UV * uv_scale).rgb;
	float surface_metallic = metallic;
	float surface_roughness = roughness;
	ALBEDO = albedo.rgb * building_surface(base, COLOR.a > 0.0 ? COLOR : default_color, texture_brightness, UV * 0.7, surface_metallic, surface_roughness);
	METALLIC = surface_metallic;
	ROUGHNESS = surface_roughness;
}
