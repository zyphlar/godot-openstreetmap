extends "res://addons/openstreetmap/horizon.gd"

# Continues the ground around the loaded tiles when openstreetmap/terrain is off. Rivers and the sea go straight on from the edge of the pictures, and without pictures from the edge of the tiles

# Places to look for water along the edge of a tile
const SAMPLES = 12
const FLAT_SINK = 0.4
# Seconds between two looks at the tiles
const INTERVAL = 0.5

var waited = 0.0
# Whether each place along the edge is water, for every side
var edges = [ ]
var square = Rect2()
# The center of the pictures that the material has
var ground_place = null

func update():
	super()
	waited = INTERVAL

# The mesh moves together with its water
func update_position():
	pass

# Keeps what it shows until all pictures are there
func show_result(result: Dictionary):
	if result.image != null and result.ground.size() == places_around(place).size():
		material_override.set_shader_parameter("ground", ImageTexture.create_from_image(result.image))
		ground_place = result.place

func _process(delta):
	super(delta)
	waited += delta
	if waited < INTERVAL or map.x == null:
		return
	waited = 0.0
	if ground_place != null and show_ground():
		return
	var corner = osm.TILE_SIZE*(Vector2(map.x-map.size, map.y-map.size)-map.reference_position)
	var new_square = Rect2(corner, osm.TILE_SIZE*(2*map.size+1)*Vector2.ONE)
	var tiles = { }
	for tile in map.tiles:
		if tile.visible and tile.data.has("water"):
			tiles[Vector2i(((Vector2(tile.position.x, tile.position.z)-corner)/osm.TILE_SIZE).round())] = tile.data.water
	var new_edges = find_water(tiles, 2*map.size+1)
	# The old mesh keeps its place until the tiles around a new center are there
	if new_edges.is_empty() or (new_edges == edges and new_square == square):
		return
	edges = new_edges
	square = new_square
	mesh = build_strips(edges)
	position = Vector3(square.position.x, -FLAT_SINK, square.position.y)
	set_uncovered(square)

func covers(tile) -> bool:
	return ground_place != null and edges == [ picture_area(ground_place) ] and edges[0].encloses(Rect2(tile.position.x, tile.position.z, osm.TILE_SIZE, osm.TILE_SIZE))

# False when the pictures don't reach around the loaded tiles
func show_ground() -> bool:
	var area = picture_area(ground_place)
	var loaded = Rect2(osm.TILE_SIZE*(Vector2(map.x-map.size, map.y-map.size)-map.reference_position), osm.TILE_SIZE*(2*map.size+1)*Vector2.ONE)
	if !area.encloses(loaded):
		return false
	if edges != [ area ]:
		edges = [ area ]
		mesh = PlaneMesh.new()
		mesh.size = area.size+2*VIEW_DISTANCE*Vector2.ONE
		position = Vector3(area.get_center().x, -FLAT_SINK, area.get_center().y)
		set_picture_area(area)
	set_uncovered(loaded)
	return true

# Returns the north, east, south and west side of a square of tiles, or nothing while one of them is missing
static func find_water(tiles: Dictionary, width: int) -> Array:
	var result = [ ]
	for side in range(4):
		var is_wet = [ ]
		for i in range(width):
			var place = [ Vector2i(i, 0), Vector2i(width-1, i), Vector2i(i, width-1), Vector2i(0, i) ][side]
			if !tiles.has(place):
				return [ ]
			for j in range(SAMPLES):
				var along = osm.TILE_SIZE*(j+0.5)/SAMPLES
				var edge = osm.TILE_SIZE-1.0
				var point = [ Vector2(along, 1.0), Vector2(edge, along), Vector2(along, edge), Vector2(1.0, along) ][side]
				is_wet.append(tiles[place].any(func(polygon): return Geometry2D.is_point_in_polygon(point, polygon)))
		# Creeks are too narrow to go on
		result.append(range(is_wet.size()).map(func(i): return is_wet[i] and ((i > 0 and is_wet[i-1]) or (i < is_wet.size()-1 and is_wet[i+1]))))
	return result

static func build_strips(sides: Array) -> ArrayMesh:
	var points = PackedVector3Array()
	var colors = PackedColorArray()
	var step = osm.TILE_SIZE/SAMPLES
	var width = step*sides[0].size()
	var add = func(rect: Rect2, is_wet: bool):
		var a = rect.position
		var b = rect.end
		for p in [ a, Vector2(b.x, a.y), b, a, b, Vector2(a.x, b.y) ]:
			points.append(Vector3(p.x, 0, p.y))
			colors.append(Color(WATER if is_wet else LAND, 0.0))
	for side in range(4):
		var from = 0
		for i in range(1, sides[side].size()+1):
			if i < sides[side].size() and sides[side][i] == sides[side][from]:
				continue
			var start = step*from
			var length = step*(i-from)
			var far = VIEW_DISTANCE+OVERLAP
			add.call([ Rect2(start, -VIEW_DISTANCE, length, far), Rect2(width-OVERLAP, start, far, length), Rect2(start, width-OVERLAP, length, far), Rect2(-VIEW_DISTANCE, start, far, length) ][side], sides[side][from])
			from = i
	# A corner is water when both of its sides are
	add.call(Rect2(-VIEW_DISTANCE, -VIEW_DISTANCE, VIEW_DISTANCE, VIEW_DISTANCE), sides[0][0] and sides[3][0])
	add.call(Rect2(width, -VIEW_DISTANCE, VIEW_DISTANCE, VIEW_DISTANCE), sides[0][-1] and sides[1][0])
	add.call(Rect2(width, width, VIEW_DISTANCE, VIEW_DISTANCE), sides[1][-1] and sides[2][-1])
	add.call(Rect2(-VIEW_DISTANCE, width, VIEW_DISTANCE, VIEW_DISTANCE), sides[2][0] and sides[3][-1])
	var normals = PackedVector3Array()
	normals.resize(points.size())
	normals.fill(Vector3.UP)
	var arrays = [ ]
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	var result = ArrayMesh.new()
	result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return result
