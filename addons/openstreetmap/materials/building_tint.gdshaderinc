// Recolors a texture with a building color from the mesh, and returns it unchanged where the vertex alpha is zero
vec3 building_tint(vec3 texture_color, vec4 vertex_color, float texture_brightness) {
	vec3 tint = mix(pow((vertex_color.rgb + vec3(0.055)) / 1.055, vec3(2.4)), vertex_color.rgb / 12.92, lessThan(vertex_color.rgb, vec3(0.04045)));
	float shade = dot(texture_color, vec3(0.2126, 0.7152, 0.0722)) / texture_brightness;
	return mix(texture_color, tint * shade, vertex_color.a);
}
