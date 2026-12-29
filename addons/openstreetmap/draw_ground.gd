@tool
extends Node2D

const WILD_GRASS = Color(0, 1, 0)
const LAWN = Color(0, 0.85, 0)

const WATER = Color(0, 0, 1)
const BARE = Color(0, 0, 0)
const ROAD = Color(1, 0, 0)
const CORNERS = 12
# Keeps the blurry edges of streets below their mesh, in units
const HIDDEN_EDGE = 0.6
# Streets this close to the ground keep plants away
const LOW = 0.6

const Tracks = preload("res://addons/openstreetmap/tracks.gd")
const Railways = preload("res://addons/openstreetmap/railways.gd")

var data = null : set = set_data

func _ready():
	queue_redraw()

func set_data(d):
	data = d
	queue_redraw()

func _draw():
	var viewport_size = get_parent().size
	scale = Vector2(viewport_size.x/osm.TILE_SIZE, viewport_size.y/osm.TILE_SIZE)
	draw_rect(Rect2(0, 0, osm.TILE_SIZE, osm.TILE_SIZE), BARE)
	if data == null:
		return
	var picture = data.ground if data.has("ground") else build(data)
	if !picture.indices.is_empty():
		RenderingServer.canvas_item_add_triangle_array(get_canvas_item(), picture.indices, picture.points, picture.colors)

# Tiles call this outside the main thread, and later triangles cover the earlier ones
static func build(data) -> Dictionary:
	var picture = { points = PackedVector2Array(), colors = PackedColorArray(), indices = PackedInt32Array() }
	# Details such as grass blades only grow where the color matches exactly
	for area in [ [ "grass", LAWN ], [ "wild_grass", WILD_GRASS ], [ "water", WATER ] ]:
		for polygon in data.get(area[0], [ ]):
			add_polygon(picture, polygon, area[1])
	for shore in data.road_network.shores if data.has("road_network") else [ ]:
		add_polygon(picture, shore, BARE)
	for building in data.get("buildings", [ ]):
		if building.bottom <= 1.0:
			for piece in building.pieces:
				add_polygon(picture, piece, BARE)
	if data.has("road_network"):
		for lot in data.road_network.lots:
			for piece in lot.pieces:
				add_polygon(picture, piece, ROAD)
		# Nothing grows inside of tunnels
		for ceiling in data.road_network.passage_ceilings:
			add_polygon(picture, ceiling.points, ROAD)
		_add_surfaces(picture, data.road_network)
	var circle = PackedVector2Array(range(CORNERS).map(func(i): return Vector2.from_angle(TAU*i/CORNERS)))
	for road in data.get("roads", [ ]):
		# Stays inside the road mesh to keep blurry splatmap edges out of sight
		var width = max(0.5, 0.5*road.width-1)
		for i in range(road.points.size()):
			var p = road.points[i]
			if i > 0 and p != road.points[i-1]:
				var side = width*(p-road.points[i-1]).normalized().orthogonal()
				add_fan(picture, PackedVector2Array([ road.points[i-1]-side, road.points[i-1]+side, p+side, p-side ]), ROAD)
			add_fan(picture, Transform2D(0.0, Vector2(width, width), 0.0, p)*circle, ROAD)
	return picture

# Covers what the streets and tracks of a tile really cover, because their lanes may lie on one side of the mapped line
static func _add_surfaces(picture: Dictionary, network: Dictionary):
	var bed = 0.5*Tracks.BED_WIDTH*network.scale
	for piece in network.pieces+network.tracks:
		for i in range(piece.visible.size()):
			# Nothing grows through roads that lie on banks and walls
			var is_supported = !piece.is_bridge and min(piece.supports[i], piece.supports[i+1]) == 1
			if !is_supported and max(abs(piece.heights[i]), abs(piece.heights[i+1])) > LOW:
				continue
			var edges = [ ]
			for j in [ i, i+1 ]:
				var sides = [ -bed, bed ] if piece.level == Railways.LEVEL else [ piece.bounds[j][0], piece.bounds[j][-1] ]
				if sides[1]-sides[0] > 2.0*HIDDEN_EDGE:
					edges.append([ piece.positions[j]+(sides[0]+HIDDEN_EDGE)*piece.offsets[j], piece.positions[j]+(sides[1]-HIDDEN_EDGE)*piece.offsets[j] ])
			if edges.size() == 2:
				add_fan(picture, PackedVector2Array([ edges[0][0], edges[0][1], edges[1][1], edges[1][0] ]), ROAD)

static func add_polygon(picture: Dictionary, polygon: PackedVector2Array, color: Color):
	add_triangles(picture, polygon, Geometry2D.triangulate_polygon(polygon), color)

# Only for convex outlines
static func add_fan(picture: Dictionary, outline: PackedVector2Array, color: Color):
	var indices = PackedInt32Array()
	for i in range(2, outline.size()):
		indices.append_array([ 0, i-1, i ])
	add_triangles(picture, outline, indices, color)

static func add_triangles(picture: Dictionary, points: PackedVector2Array, indices: PackedInt32Array, color: Color):
	var first = picture.points.size()
	picture.points.append_array(points)
	for i in indices:
		picture.indices.append(first+i)
	for i in range(points.size()):
		picture.colors.append(color)
