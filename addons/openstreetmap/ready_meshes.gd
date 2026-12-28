extends RefCounted

# Lets the map server build the largest meshes of a finished tile, which phones only have to show
# Raise TWM_VERSION in osm.gd after changes to any of these builders, because finished tiles keep their meshes

const Tile = preload("res://addons/openstreetmap/scripts/tile3d.gd")
const BUILDERS = {
	"roads": preload("res://addons/openstreetmap/roads.gd"),
	"bridges": preload("res://addons/openstreetmap/bridges.gd"),
	"tracks": preload("res://addons/openstreetmap/tracks.gd"),
	"ground": preload("res://addons/openstreetmap/ground.gd"),
	"collider": preload("res://addons/openstreetmap/collider.gd"),
}
# Collision faces get rounded to this many units, which makes the download smaller
const ROUNDING = 1.0/64

# Appends the meshes to a tile that gen_twm wrote
static func add_to(file: String):
	var data = Tile.read_twm(file)
	var result = { }
	for name in BUILDERS:
		var builder = BUILDERS[name].new()
		result[name] = _pack(builder.build(data))
		builder.free()
	var out = FileAccess.open(file, FileAccess.READ_WRITE)
	out.seek_end()
	out.store_var(result)
	out.close()

static func _pack(built):
	if built is Dictionary:
		var result = { }
		for part in built:
			var faces = built[part]
			for i in range(faces.size()):
				faces[i] = faces[i].snappedf(ROUNDING)
			result[part] = faces
		return result
	if built == null:
		return null
	var mesh = ArrayMesh.new()
	for i in range(built.get_surface_count()):
		var tool = SurfaceTool.new()
		tool.create_from(built, i)
		tool.index()
		tool.optimize_indices_for_cache()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, tool.commit_to_arrays(), [ ], { }, Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES)
	var surfaces = mesh.get("_surfaces")
	for surface in surfaces:
		surface.erase("material")
	return surfaces

# True when the tile has a mesh for this map object, and objects with changed settings have to build their own
static func has(data: Dictionary, object: Node) -> bool:
	return data.has("meshes") and _name_of(object) != "" and _has_default_settings(object)

# Returns what the build function of the map object would return
static func restore(data: Dictionary, object: Node):
	var stored = data.meshes[_name_of(object)]
	if !(stored is Array):
		return stored
	var mesh = ArrayMesh.new()
	mesh.set("_surfaces", stored)
	for i in range(mesh.get_surface_count() if "material" in object else 0):
		mesh.surface_set_material(i, object.material)
	return mesh if mesh.get_surface_count() > 0 or !("ground" == _name_of(object)) else null

static func _name_of(object: Node) -> String:
	for name in BUILDERS:
		if object.get_script() == BUILDERS[name]:
			return name
	return ""

# Compares with a new object, because exported games don't know the default values of a script
static func _has_default_settings(object: Node) -> bool:
	var fresh = object.get_script().new()
	var result = object.get_script().get_script_property_list().all(func(property): return property.usage & PROPERTY_USAGE_EDITOR == 0 or property.usage & PROPERTY_USAGE_SCRIPT_VARIABLE == 0 or property.type == TYPE_OBJECT or object.get(property.name) == fresh.get(property.name))
	fresh.free()
	return result
