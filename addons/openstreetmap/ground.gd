extends MeshInstance3D

@export var use_splatmap : bool = true

# The ground of most tiles is a single square, and streets below it need a mesh with openings
var square = null

func _ready():
	square = mesh
	var size = osm.TILE_SIZE+0.1
	mesh.size = Vector2(size, size)
	transform = Transform3D(Basis.IDENTITY, Vector3(0.5*size, 0, 0.5*size))
	# Each tile needs its own material because the splatmap differs per tile
	var material = get_surface_override_material(0)
	if material != null:
		set_surface_override_material(0, material.duplicate())

func clear():
	mesh = square

func update_data(data):
	mesh = square if data.road_network.ground.is_empty() else build_mesh(data.road_network.ground, square.size.x)

static func build_mesh(triangles: PackedVector2Array, size: float) -> Mesh:
	var surface = SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for p in triangles:
		surface.set_normal(Vector3.UP)
		surface.set_tangent(Plane(1, 0, 0, 1))
		surface.set_uv(p/size)
		surface.add_vertex(Vector3(p.x-0.5*size, 0, p.y-0.5*size))
	return surface.commit()

func set_ground_texture(t):
	if use_splatmap:
		var mat = get_surface_override_material(0)
		if mat != null:
			if mat is StandardMaterial3D:
				mat.albedo_texture = t
			elif mat is ShaderMaterial:
				mat.set_shader_parameter("splatmap", t)
