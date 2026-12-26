shader_type spatial;

#include "res://addons/openstreetmap/materials/vertex_color.gdshaderinc"

// Vertex colors carry the surface color, and their alpha is 0 for plain surfaces, 0.5 for slabs and 1 for paint
uniform sampler2D noise : repeat_enable, filter_linear_mipmap_anisotropic;
uniform float grain : hint_range(0.0, 1.0) = 0.35;
uniform float wear : hint_range(0.0, 1.0) = 0.35;
uniform float slab_size = 1.5;

varying vec3 world_position;
// Raise this when surfaces that lie on each other flicker in the distance
const float LAYER_SORTING = 0.25;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// Moves along the view, which changes the depth and nothing on the screen
	vec3 camera = (inverse(MODELVIEW_MATRIX) * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	VERTEX = mix(VERTEX, camera, LAYER_SORTING * clamp(UV2.x, 0.0, 0.05));
}

void fragment() {
	float fine = texture(noise, world_position.xz * 0.35).r;
	float patches = texture(noise, world_position.xz * 0.013).r;
	vec3 color = linear_vertex_color(COLOR.rgb);
	float paint = step(0.75, COLOR.a);
	float slabs = step(0.25, COLOR.a) * (1.0 - paint);
	color *= 1.0 + grain * (fine - 0.5) + grain * (patches - 0.5);

	vec2 cell = UV / slab_size;
	vec2 blur = fwidth(cell) + 0.0001;
	vec2 edge = abs(fract(cell - 0.5) - 0.5);
	vec2 joint = (1.0 - smoothstep(vec2(0.008), vec2(0.008) + blur, edge)) * clamp(0.03 / blur, 0.0, 1.0);
	color *= 1.0 - 0.45 * slabs * max(joint.x, joint.y);

	vec3 worn = mix(color, vec3(0.05), wear * smoothstep(0.45, 0.8, fine));
	ALBEDO = mix(color, worn, paint);
	ROUGHNESS = mix(0.92, 0.7, paint);
	SPECULAR = 0.3;
}
