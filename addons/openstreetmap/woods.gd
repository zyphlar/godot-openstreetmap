extends Node3D

# Plants simple trees in mapped woods and forests. plant chooses their places when a tile is converted, and the node draws them
# Trees that are mapped one by one belong to forest.gd

const Shapes = preload("res://addons/openstreetmap/shapes.gd")

@export var material : Material

# Distances and sizes are in meters
const SPACING = 8.5
const ROAD_GAP = 3.5
const BUILDING_GAP = 3.0
const HEIGHTS = { "evergreen": Vector2(12.0, 23.0), "deciduous": Vector2(9.0, 16.0) }
# Every tree without a known kind is one of these
const KINDS = [ "evergreen", "deciduous" ]
const LEAVES = { "needleleaved": "evergreen", "broadleaved": "deciduous", "evergreen": "evergreen", "deciduous": "deciduous" }
# Phones and browsers draw this part of all trees, and make them wider
const PHONE_SHARE = 0.5
const PHONE_WIDTH = 1.35
# Trees this close to the center are solid, in units
const SOLID_DISTANCE = 45.0
const STEP = 8.0
const TRUNK_RADIUS = 0.35
const HIGHEST = 40.0

const GREENS = { "evergreen": [ Color(0.11, 0.23, 0.13), Color(0.2, 0.33, 0.17) ], "deciduous": [ Color(0.22, 0.36, 0.13), Color(0.42, 0.5, 0.2) ] }

static var meshes = { }

var body = null
var trunks = [ ]
var last_center = Vector2.INF

# Returns "evergreen", "deciduous", "mixed", or an empty string for areas without trees
static func kind_of(tags: Dictionary) -> String:
	if tags.get("natural", "") != "wood" and tags.get("landuse", "") != "forest":
		return ""
	return LEAVES.get(tags.get("leaf_type", ""), LEAVES.get(tags.get("leaf_cycle", ""), "mixed") if !tags.has("leaf_type") else "mixed")

# Returns the places of the trees by their kind in a random order. Woods are polygons with a kind, and place is the number of the tile
static func plant(woods: Array, network: Dictionary, buildings: Array, water: Array, rect: Rect2, scale: float, place: Vector2i) -> Dictionary:
	var spacing = SPACING*scale
	var count = ceili(rect.size.x/spacing)
	spacing = rect.size.x/count
	var trees = { }
	for wood in woods:
		for cell in _cells(_bounds(wood.points), spacing, count):
			var number = hash([ place, cell ])
			var p = spacing*(Vector2(cell)+Vector2(0.12+0.76*(number%97)/96.0, 0.12+0.76*(number/97%89)/88.0))
			if !trees.has(cell) and Geometry2D.is_point_in_polygon(p, wood.points):
				trees[cell] = { p = p, kind = wood.kind if wood.kind != "mixed" else KINDS[number/8633%2], number = number }
	if trees.is_empty():
		return { }
	for piece in network.pieces+network.tracks:
		for i in range(piece.positions.size()-1):
			var reach = max(-min(piece.bounds[i][0], piece.bounds[i+1][0]), max(piece.bounds[i][-1], piece.bounds[i+1][-1]))+ROAD_GAP*scale
			_clear(trees, Rect2(piece.positions[i], Vector2.ZERO).expand(piece.positions[i+1]).grow(reach), spacing, count, func(p): return Geometry2D.get_closest_point_to_segment(p, piece.positions[i], piece.positions[i+1]).distance_to(p) < reach)
	for polygon in buildings.map(func(building): return building.points)+water+network.areas.map(func(area): return area.points)+network.lots.reduce(func(all, lot): return all+lot.pieces, [ ]):
		if polygon.size() > 2:
			_clear(trees, _bounds(polygon).grow(BUILDING_GAP*scale), spacing, count, func(p): return Geometry2D.is_point_in_polygon(p, polygon) or _distance_to(p, polygon) < BUILDING_GAP*scale)
	var order = trees.values()
	order.sort_custom(func(a, b): return a.number < b.number)
	var result = { }
	for kind in KINDS:
		result[kind] = PackedVector2Array(order.filter(func(tree): return tree.kind == kind).map(func(tree): return tree.p))
	return result

static func _bounds(points) -> Rect2:
	var result = Rect2(points[0], Vector2.ZERO)
	for p in points:
		result = result.expand(p)
	return result

static func _cells(box: Rect2, spacing: float, count: int) -> Array:
	var from = Vector2i((box.position/spacing).floor()).clamp(Vector2i.ZERO, Vector2i(count-1, count-1))
	var to = Vector2i((box.end/spacing).floor()).clamp(Vector2i.ZERO, Vector2i(count-1, count-1))
	var result = [ ]
	for x in range(from.x, to.x+1):
		for y in range(from.y, to.y+1):
			result.append(Vector2i(x, y))
	return result

static func _clear(trees: Dictionary, box: Rect2, spacing: float, count: int, is_blocked: Callable):
	if box.end.x < 0 or box.end.y < 0 or box.position.x > spacing*count or box.position.y > spacing*count:
		return
	for cell in _cells(box, spacing, count):
		if trees.has(cell) and is_blocked.call(trees[cell].p):
			trees.erase(cell)

static func _distance_to(p: Vector2, polygon) -> float:
	var nearest = INF
	for i in range(polygon.size()):
		nearest = min(nearest, Geometry2D.get_closest_point_to_segment(p, polygon[i-1], polygon[i]).distance_to(p))
	return nearest

# Tiles call this outside the main thread. The buffers have the layout of a MultiMesh with colors
func build(data) -> Dictionary:
	var result = { trunks = [ ], buffers = { } }
	var is_simple = OS.has_feature("web") or OS.has_feature("mobile")
	var scale = data.road_network.scale
	for kind in data.woods:
		var places = data.woods[kind]
		if is_simple:
			places = places.slice(0, ceili(PHONE_SHARE*places.size()))
		var buffer = PackedFloat32Array()
		for p in places:
			var random = fposmod(p.x*7.31+p.y*3.17, 1.0)
			var height = scale*lerp(HEIGHTS[kind].x, HEIGHTS[kind].y, random)
			var width = height*lerp(0.85, 1.15, fposmod(p.x*2.77, 1.0))*(PHONE_WIDTH if is_simple else 1.0)
			var turn = Basis(Vector3.UP, TAU*random)
			var ground = data.terrain.ground_at(p)
			var color = GREENS[kind][0].lerp(GREENS[kind][1], fposmod(p.y*5.13, 1.0))
			buffer.append_array([ width*turn.x.x, 0.0, width*turn.z.x, p.x, 0.0, height, 0.0, ground, width*turn.x.z, 0.0, width*turn.z.z, p.y, color.r, color.g, color.b, 1.0 ])
			result.trunks.append(Vector3(p.x, ground, p.y))
		result.buffers[kind] = buffer
	return result

func show_built(built):
	clear()
	trunks = built.trunks
	for kind in built.buffers:
		var buffer = built.buffers[kind]
		var trees = get_trees(kind)
		trees.multimesh.instance_count = 0
		if buffer.is_empty():
			continue
		trees.multimesh.instance_count = buffer.size()/16
		trees.multimesh.buffer = buffer
	last_center = Vector2.INF

func update_data(data):
	show_built(build(data))

func clear():
	trunks = [ ]
	if body != null:
		body.queue_free()
		body = null
	for child in get_children():
		if child is MultiMeshInstance3D:
			child.multimesh.instance_count = 0

func get_trees(kind: String) -> MultiMeshInstance3D:
	if !has_node(kind):
		var node = MultiMeshInstance3D.new()
		node.name = kind
		node.multimesh = MultiMesh.new()
		node.multimesh.transform_format = MultiMesh.TRANSFORM_3D
		node.multimesh.use_colors = true
		if !meshes.has(kind):
			meshes[kind] = make_mesh(kind, material)
		node.multimesh.mesh = meshes[kind]
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(node)
	return get_node(kind)

# The map calls this with the center in every frame
func set_center(p: Vector2):
	if trunks.is_empty() or p.distance_squared_to(last_center) < STEP*STEP:
		return
	last_center = p
	if body != null:
		body.queue_free()
		body = null
	if p.distance_to(p.clamp(Vector2.ZERO, osm.TILE_SIZE*Vector2.ONE)) > SOLID_DISTANCE:
		return
	var near = trunks.filter(func(trunk): return Vector2(trunk.x, trunk.z).distance_squared_to(p) < SOLID_DISTANCE*SOLID_DISTANCE)
	if near.is_empty():
		return
	body = StaticBody3D.new()
	var shape = CylinderShape3D.new()
	shape.radius = TRUNK_RADIUS
	shape.height = 0.5*HIGHEST
	var id = body.create_shape_owner(body)
	for trunk in near:
		id = body.create_shape_owner(body)
		body.shape_owner_set_transform(id, Transform3D(Basis.IDENTITY, trunk+Vector3(0, 0.25*HIGHEST, 0)))
		body.shape_owner_add_shape(id, shape)
	add_child(body)

# Trees are one unit high here, and all tiles share them. The color of the instance tints the leaves
static func make_mesh(kind: String, paint: Material) -> Mesh:
	var shapes = Shapes.new()
	if kind == "evergreen":
		_add_cone(shapes, 0.12, 0.62, 0.19, 5, 0.0)
		_add_cone(shapes, 0.42, 1.0, 0.13, 5, 0.6)
	else:
		_add_crown(shapes, [ 0.24, 0.45, 0.8, 1.0 ], [ 0.0, 0.3, 0.24, 0.0 ], 5)
	shapes.uv = Vector2.ONE
	_add_cone(shapes, -0.03, 0.4, 0.035, 3, 0.0)
	return shapes.commit(paint)

static func _add_cone(shapes, bottom: float, top: float, radius: float, sides: int, turn: float):
	for i in range(sides):
		var a = Vector3(radius, 0, 0).rotated(Vector3.UP, turn+TAU*i/sides)
		var b = Vector3(radius, 0, 0).rotated(Vector3.UP, turn+TAU*(i+1)/sides)
		var rise = Vector3(0, 0.4*radius, 0)
		shapes.add_triangle(a+Vector3(0, bottom, 0), b+Vector3(0, bottom, 0), Vector3(0, top, 0), a+rise, b+rise, a+b+rise)

static func _add_crown(shapes, heights: Array, radii: Array, sides: int):
	var middle = Vector3(0, 0.5*(heights[0]+heights[-1]), 0)
	for i in range(heights.size()-1):
		for j in range(sides):
			var corners = [ ]
			for part in [ [ i, j ], [ i, j+1 ], [ i+1, j+1 ], [ i+1, j ] ]:
				corners.append(Vector3(radii[part[0]], heights[part[0]], 0).rotated(Vector3.UP, TAU*(part[1]+0.5*part[0])/sides))
			for face in [ [ 0, 1, 2 ], [ 0, 2, 3 ] ]:
				var points = face.map(func(k): return corners[k])
				if (points[1]-points[0]).cross(points[2]-points[0]).length() > 0.0001:
					shapes.add_triangle(points[0], points[1], points[2], points[0]-middle, points[1]-middle, points[2]-middle)
