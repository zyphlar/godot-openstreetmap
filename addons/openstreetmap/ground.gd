extends MeshInstance3D

const Terrain = preload("res://addons/openstreetmap/terrain.gd")
const Collider = preload("res://addons/openstreetmap/collider.gd")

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
	show_built(build(data))

func show_built(built):
	mesh = built if built != null else square

# Tiles call this outside the main thread, so it only returns the mesh
func build(data):
	var size = osm.TILE_SIZE+0.1
	if !data.terrain.grid.is_empty():
		return build_hills(data.road_network.ground, data.terrain, size)
	return null if data.road_network.ground.is_empty() else build_mesh(data.road_network.ground, size)

static func build_hills(triangles: PackedVector2Array, terrain, size: float) -> Mesh:
	var points = Collider.ground_faces(triangles, terrain)
	var arrays = [ ]
	arrays.resize(Mesh.ARRAY_MAX)
	var normals = PackedVector3Array()
	var tangents = PackedFloat32Array()
	var uvs = PackedVector2Array()
	for i in range(points.size()):
		var p = Vector2(points[i].x, points[i].z)
		normals.append(Terrain.normal_at(terrain.grid, p, terrain.size))
		tangents.append_array([ 1.0, 0.0, 0.0, 1.0 ])
		uvs.append(p/size)
		points[i] -= Vector3(0.5*size, 0, 0.5*size)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TANGENT] = tangents
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	var result = ArrayMesh.new()
	result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return result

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
