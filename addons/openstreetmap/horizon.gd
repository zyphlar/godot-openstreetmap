extends MeshInstance3D

# Continues the hills around the loaded tiles with simple ground from the same elevation pictures, and colors it with pictures of the ground from above. The map node adds one of these when openstreetmap/terrain is on

const Terrain = preload("res://addons/openstreetmap/terrain.gd")
const Browser = preload("res://addons/openstreetmap/scripts/browser.gd")
const SHADER = preload("res://addons/openstreetmap/materials/horizon.gdshader")

# Pictures in each direction from the one in the center
const RINGS = 1
# Cells across a picture
const CELLS = 32
# Pixels across a picture of the ground, and phones use half of them
const GROUND_PIXELS = 512
# Seconds between two updates while pictures still arrive
const PAUSE = 2.0
const LAND = Color(0.4, 0.48, 0.28)
const ROCK = Color(0.45, 0.4, 0.32)
const WATER = Color(0.15, 0.68, 0.95)
# The simple ground lies this far below the tiles and reaches this far under their edges, in units
const SINK = 2.0
# Pictures of the ground have this color where the sea is, see cut_map.cpp
const SEA = 0x3c7a9f
const OVERLAP = 6.0
# The shader has room for this many rows of tiles
const MAX_COLUMNS = 9

# Cameras need at least this far distance to show all of it
const VIEW_DISTANCE = 6000.0

var map
# The picture in the center, and those that the mesh and its colors show
var place = null
var shown = [ ]
var shown_ground = [ ]
var job = null
var pause = 0.0

func _init():
	name = "Horizon"
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	material_override = ShaderMaterial.new()
	material_override.shader = SHADER

# Lists the pictures that this device still has to download
func missing_downloads() -> Array:
	var places = places_around(center_place())
	var result = [ ]
	if osm.terrain:
		result = places.map(func(p): return { url = osm.picture_url(p), file = Terrain.picture_file(p.x, p.y) })
	result.append_array(places.map(func(p): return { url = osm.ground_url(p), file = osm.ground_file(p) }))
	return result.filter(func(picture): return !FileAccess.file_exists(picture.file))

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
	var places = places_around(center_place())
	var stored = places.filter(func(p): return FileAccess.file_exists(Terrain.picture_file(p.x, p.y))) if osm.terrain else [ ]
	var ground = places.filter(func(p): return FileAccess.file_exists(osm.ground_file(p)))
	if job != null or (place == center_place() and stored == shown and ground == shown_ground):
		return
	if place == center_place() and pause > 0.0 and ground.size() < places.size():
		return
	pause = PAUSE
	job = { place = center_place(), stored = stored, ground = ground, pixels = GROUND_PIXELS/(2 if Browser.is_on_phone() else 1) }
	if OS.has_feature("nothreads"):
		build(job)
		job.task = -1
	else:
		job.task = osm.start_job(build.bind(job))

func update_position():
	set_uncovered(Rect2(osm.TILE_SIZE*(Vector2(map.x-map.size, map.y-map.size)-map.reference_position), osm.TILE_SIZE*(2*map.size+1)*Vector2.ONE))
	if place != null:
		var area = picture_area(place)
		position = Vector3(area.position.x, 0, area.position.y)
		set_picture_area(area)

func set_picture_area(area: Rect2):
	material_override.set_shader_parameter("picture_area", Vector4(area.position.x, area.position.y, area.size.x, area.size.y))

# Pass the place of the square of tiles in the scene
func set_uncovered(area: Rect2):
	material_override.set_shader_parameter("tiles", Vector4(area.position.x, area.position.y, area.end.x, area.end.y))
	update_drawn()

# Call this when a tile has its ground. Those without one leave the simple ground visible, or show their own plain square where it doesn't reach
func update_drawn():
	var columns = 2*map.size+1
	var rows = PackedInt32Array()
	rows.resize(MAX_COLUMNS)
	for tile in map.tiles:
		var cell = Vector2i(tile.x-map.x+map.size, tile.y-map.y+map.size) if tile.x != null else -Vector2i.ONE
		if cell == cell.clamp(Vector2i.ZERO, (columns-1)*Vector2i.ONE) and (tile.is_drawn or !covers(tile)):
			rows[cell.y] |= 1 << cell.x
			tile.show_ground(true)
		elif !tile.is_drawn:
			tile.show_ground(false)
	material_override.set_shader_parameter("columns", columns)
	material_override.set_shader_parameter("drawn", rows)

# Tells whether the simple ground reaches below a tile
func covers(tile) -> bool:
	return mesh != null and Vector2i(tile.x, tile.y)/Terrain.TILES in shown

# Returns the place of all pictures together in the scene
func picture_area(middle: Vector2i) -> Rect2:
	return Rect2(osm.TILE_SIZE*(Vector2(Terrain.TILES*(middle-RINGS*Vector2i.ONE))-map.reference_position), osm.TILE_SIZE*Terrain.TILES*(2*RINGS+1)*Vector2.ONE)

func _process(delta):
	pause -= delta
	if job == null:
		if pause <= 0.0 and pause+delta > 0.0:
			update()
		return
	if job.task != -1 and osm.is_running(job.task):
		return
	place = job.place
	shown = job.stored
	shown_ground = job.ground
	show_result(job)
	job = null
	# The center may have moved on in the meantime
	update()

func show_result(result: Dictionary):
	mesh = result.mesh
	update_drawn()
	if result.image != null:
		material_override.set_shader_parameter("ground", ImageTexture.create_from_image(result.image))

# Runs outside the main thread
static func build(target: Dictionary):
	target.image = join_ground(target)
	build_mesh(target)

# Returns all pictures of the ground as one, or null without any
static func join_ground(target: Dictionary):
	if target.ground.is_empty():
		return null
	var result = Image.create_empty((2*RINGS+1)*target.pixels, (2*RINGS+1)*target.pixels, false, Image.FORMAT_RGB8)
	result.fill(LAND)
	for p in target.ground:
		var image = Image.new()
		if image.load_png_from_buffer(FileAccess.get_file_as_bytes(osm.ground_file(p))) != OK:
			continue
		image.convert(Image.FORMAT_RGB8)
		if image.get_width() != target.pixels:
			image.resize(target.pixels, target.pixels, Image.INTERPOLATE_BILINEAR)
		result.blit_rect(image, Rect2i(Vector2i.ZERO, target.pixels*Vector2i.ONE), target.pixels*(p-target.place+RINGS*Vector2i.ONE))
	result.generate_mipmaps()
	return result

static func build_mesh(target: Dictionary):
	target.mesh = null
	if target.stored.is_empty():
		return
	var wide = (2*RINGS+1)*CELLS+1
	var cell = Terrain.TILES*osm.TILE_SIZE/CELLS
	var corner = target.place-RINGS*Vector2i.ONE
	var images = { }
	var seas = { }
	for p in target.ground:
		var image = Image.new()
		if image.load_png_from_buffer(FileAccess.get_file_as_bytes(osm.ground_file(p))) == OK:
			image.convert(Image.FORMAT_RGB8)
			seas[p] = image
	for p in target.stored:
		var image = Terrain.load_picture(p.x, p.y)
		if image != null:
			images[p] = image
	var points = PackedVector3Array()
	var is_wet = PackedByteArray()
	for row in range(wide):
		var scale = osm.scale_at(Terrain.TILES*(corner.y+float(row)/CELLS))
		for column in range(wide):
			var height = 0.0 if _is_sea(seas, corner, column, row) else _height_at(images, corner, column, row)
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
			var color = WATER if is_wet[i] else LAND.lerp(ROCK, smoothstep(0.1, 0.4, 1.0-normal.y))
			# Tells the shader to use this color where there's no picture of the ground
			color.a = float(target.ground.has(corner+Vector2i(mini(column, wide-2), mini(row, wide-2))/CELLS))
			colors.append(color)
	var indexes = PackedInt32Array()
	for row in range(wide-1):
		for column in range(wide-1):
			if images.has(corner+Vector2i(column, row)/CELLS):
				var i = row*wide+column
				indexes.append_array([ i, i+1, i+wide+1, i, i+wide+1, i+wide ])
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

static func _is_sea(seas: Dictionary, corner: Vector2i, column: int, row: int) -> bool:
	var place = corner+Vector2i(column, row)/CELLS
	if !seas.has(place):
		return false
	var step = seas[place].get_width()/CELLS
	return seas[place].get_pixelv(step*(Vector2i(column, row)-CELLS*(place-corner))).to_rgba32() >> 8 == SEA

# Corners between two pictures use the first one that's stored, and count as low land without any
static func _height_at(images: Dictionary, corner: Vector2i, column: int, row: int) -> float:
	var step = Terrain.PIXELS/CELLS
	for side in [ Vector2i.ZERO, Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1) ]:
		var place = corner+(Vector2i(column, row)-side)/CELLS
		if images.has(place) and column >= side.x and row >= side.y:
			var pixel = step*(Vector2i(column, row)-CELLS*(place-corner))
			return Terrain.pixel_height(images[place], mini(pixel.x, Terrain.PIXELS-1), mini(pixel.y, Terrain.PIXELS-1))
	return 1.0
