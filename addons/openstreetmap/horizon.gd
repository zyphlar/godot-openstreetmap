extends MeshInstance3D

# Continues the hills around the loaded tiles with simple ground from the same elevation pictures. The map node adds one of these when openstreetmap/terrain is on

const Terrain = preload("res://addons/openstreetmap/terrain.gd")
const SHADER = preload("res://addons/openstreetmap/materials/horizon.gdshader")

# Pictures in each direction from the one in the center
const RINGS = 1
# Cells across a picture
const CELLS = 32
const LAND = Color(0.4, 0.48, 0.28)
const ROCK = Color(0.45, 0.4, 0.32)
const WATER = Color(0.15, 0.68, 0.95)
# The simple ground lies this far below the tiles and reaches this far under their edges, in units
const SINK = 2.0
const OVERLAP = 6.0

# Cameras need at least this far distance to show all of it
const VIEW_DISTANCE = 6000.0

var map
# The picture in the center, and those that the mesh shows
var place = null
var shown = [ ]
var job = null

func _init():
	name = "Horizon"
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	material_override = ShaderMaterial.new()
	material_override.shader = SHADER

# Lists the pictures that this device still has to download
func missing_downloads() -> Array:
	return places_around(center_place()).filter(func(p): return !FileAccess.file_exists(Terrain.picture_file(p.x, p.y))).map(func(p): return { url = osm.picture_url(p), file = Terrain.picture_file(p.x, p.y) })

func center_place() -> Vector2i:
	return Vector2i(map.x, map.y)/Terrain.TILES

static func places_around(center: Vector2i) -> Array:
	var result = [ ]
	for i in range(-RINGS, RINGS+1):
		for j in range(-RINGS, RINGS+1):
			result.append(center+Vector2i(i, j))
	return result

# Call this when the center moves or a picture arrives
func update():
	if map.x == null:
		return
	update_position()
	var stored = places_around(center_place()).filter(func(p): return FileAccess.file_exists(Terrain.picture_file(p.x, p.y)))
	if job != null or (place == center_place() and stored == shown):
		return
	job = { place = center_place(), stored = stored }
	if OS.has_feature("nothreads"):
		build(job)
		job.task = -1
	else:
		job.task = osm.start_job(build.bind(job))

func update_position():
	if place != null:
		position = osm.TILE_SIZE*Vector3(Terrain.TILES*(place.x-RINGS)-map.reference_position.x, 0, Terrain.TILES*(place.y-RINGS)-map.reference_position.y)
	var from = osm.TILE_SIZE*(Vector2(map.x-map.size, map.y-map.size)-map.reference_position)+OVERLAP*Vector2.ONE
	var to = osm.TILE_SIZE*(Vector2(map.x+map.size+1, map.y+map.size+1)-map.reference_position)-OVERLAP*Vector2.ONE
	material_override.set_shader_parameter("tiles", Vector4(from.x, from.y, to.x, to.y))

func _process(_delta):
	if job == null or (job.task != -1 and osm.is_running(job.task)):
		return
	place = job.place
	shown = job.stored
	mesh = job.mesh
	job = null
	# The center may have moved on in the meantime
	update()

# Runs outside the main thread
static func build(target: Dictionary):
	var wide = (2*RINGS+1)*CELLS+1
	var cell = Terrain.TILES*osm.TILE_SIZE/CELLS
	var corner = target.place-RINGS*Vector2i.ONE
	var images = { }
	for p in target.stored:
		var image = Terrain.load_picture(p.x, p.y)
		if image != null:
			images[p] = image
	var points = PackedVector3Array()
	var is_wet = PackedByteArray()
	for row in range(wide):
		var scale = osm.scale_at(Terrain.TILES*(corner.y+float(row)/CELLS))
		for column in range(wide):
			var height = _height_at(images, corner, column, row)
			is_wet.append(int(height <= 0.0))
			points.append(Vector3(cell*column, max(height, 0.0)*scale-SINK, cell*row))
	var normals = PackedVector3Array()
	var colors = PackedColorArray()
	for row in range(wide):
		for column in range(wide):
			var i = row*wide+column
			var across = points[i+int(column < wide-1)]-points[i-int(column > 0)]
			var down = points[i+wide*int(row < wide-1)]-points[i-wide*int(row > 0)]
			var normal = down.cross(across).normalized()
			normals.append(normal)
			colors.append(WATER if is_wet[i] else LAND.lerp(ROCK, smoothstep(0.1, 0.4, 1.0-normal.y)))
	var indexes = PackedInt32Array()
	for row in range(wide-1):
		for column in range(wide-1):
			if images.has(corner+Vector2i(column, row)/CELLS):
				var i = row*wide+column
				indexes.append_array([ i, i+1, i+wide+1, i, i+wide+1, i+wide ])
	target.mesh = null
	if indexes.is_empty():
		return
	var arrays = [ ]
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indexes
	target.mesh = ArrayMesh.new()
	target.mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

# Corners between two pictures use the first one that's stored, and count as low land without any
static func _height_at(images: Dictionary, corner: Vector2i, column: int, row: int) -> float:
	var step = Terrain.PIXELS/CELLS
	for side in [ Vector2i.ZERO, Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1) ]:
		var place = corner+(Vector2i(column, row)-side)/CELLS
		if images.has(place) and column >= side.x and row >= side.y:
			var pixel = step*(Vector2i(column, row)-CELLS*(place-corner))
			return Terrain.pixel_height(images[place], mini(pixel.x, Terrain.PIXELS-1), mini(pixel.y, Terrain.PIXELS-1))
	return 1.0
