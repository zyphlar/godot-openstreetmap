extends RefCounted

# Lowers the water of a tile below the ground around it, with banks that cars and people can climb
# Roads, buildings and lots that stand in water without a bridge get solid ground below them

const Geometry = preload("res://addons/openstreetmap/global/geometry.gd")
const Cuttings = preload("res://addons/openstreetmap/cuttings.gd")

# These are in meters. Everything that stands in water has to reach down this far
const DEPTH = 0.5
const BANK = 1.6
# Water that's narrower than two banks gets steep ones
const NARROW_BANK = 0.35
const ROAD_MARGIN = 0.8
const BUILDING_MARGIN = 0.4
# Banks end a bit below the surface
const DIP = 0.03
# Edges this close to the border of the tile go on in the next one, in units
const BORDER = 0.05

# Cuts the water out of the ground triangles of a network and adds water_faces with the surface and the banks, and shores with the outlines of the banks.
# Call it once the network has its lots, and it takes away the openings that the network remembers for it
static func add_to(network: Dictionary, water: Array, buildings: Array, rect: Rect2, scale: float):
	var openings = network.openings.filter(func(outline): return Cuttings._box(outline).intersects(rect))
	network.erase("openings")
	network.water_faces = PackedVector3Array()
	network.shores = [ ]
	var areas = [ ]
	for polygon in water:
		areas.append_array(_clip(polygon, openings))
	if areas.is_empty():
		return
	var merged = Cuttings._merge(areas)
	network.ground = Cuttings.open_ground(openings+areas, rect)
	var faces = network.water_faces
	var depth = DEPTH*scale
	for outline in merged.outlines:
		for piece in Geometry.polygon_pieces(outline, merged.islands.filter(func(island): return Cuttings._box(island).intersects(Cuttings._box(outline)))):
			for part in Geometry2D.intersect_polygons(piece, _corners(rect)):
				_add_flat(faces, part, -depth)
	for outline in merged.outlines:
		_add_banks(network, outline, true, merged, rect, scale)
	for island in merged.islands:
		_add_banks(network, island, false, merged, rect, scale)
	var boxes = merged.outlines.map(func(outline): return Cuttings._box(outline))
	for piece in network.pieces+network.tracks:
		if piece.is_bridge:
			continue
		for i in range(piece.positions.size()-1):
			var quad = PackedVector2Array()
			for corner in [ [ i, 0, -1 ], [ i, -1, 1 ], [ i+1, -1, 1 ], [ i+1, 0, -1 ] ]:
				quad.append(piece.positions[corner[0]]+(piece.bounds[corner[0]][corner[1]]+corner[2]*ROAD_MARGIN*scale)*piece.offsets[corner[0]])
			_add_mound(network, quad, [ 1, 3 ], merged, boxes, scale)
	for outline in network.junctions.filter(func(junction): return !junction.get("is_bridge", false)).map(func(junction): return junction.outline)+network.areas.map(func(area): return area.points)+network.lots.reduce(func(all, lot): return all+lot.pieces, [ ]):
		_add_mound(network, outline, range(outline.size()), merged, boxes, scale)
	for building in buildings:
		if building.bottom < scale:
			for outline in Geometry2D.offset_polygon(building.points, BUILDING_MARGIN*scale):
				_add_mound(network, outline, range(outline.size()), merged, boxes, scale)

static func _corners(rect: Rect2) -> PackedVector2Array:
	return PackedVector2Array([ rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y) ])

static func _clip(polygon: PackedVector2Array, openings: Array) -> Array:
	var box = Cuttings._box(polygon)
	var near = openings.filter(func(outline): return Cuttings._box(outline).intersects(box))
	return [ polygon ] if near.is_empty() else Geometry.polygon_pieces(polygon, near)

# Looks up from below as seen by the physics engine without the right order of the corners
static func _add_triangle(faces: PackedVector3Array, a: Vector3, b: Vector3, c: Vector3):
	var turn = Vector2(b.x-a.x, b.z-a.z).cross(Vector2(c.x-a.x, c.z-a.z))
	faces.append_array([ a, b, c ] if turn > 0 else [ a, c, b ])

static func _add_flat(faces: PackedVector3Array, polygon: PackedVector2Array, height: float):
	var indices = Geometry2D.triangulate_polygon(polygon)
	for i in range(0, indices.size(), 3):
		var corners = [ 0, 1, 2 ].map(func(j): return Vector3(polygon[indices[i+j]].x, height, polygon[indices[i+j]].y))
		_add_triangle(faces, corners[0], corners[1], corners[2])

# Returns the borders of the tile that a point lies on
static func _sides_at(p: Vector2, rect: Rect2) -> Array:
	return [ p.x < rect.position.x+BORDER, p.x > rect.end.x-BORDER, p.y < rect.position.y+BORDER, p.y > rect.end.y-BORDER ]

static func _on_border(a: Vector2, b: Vector2, rect: Rect2) -> bool:
	var first = _sides_at(a, rect)
	var second = _sides_at(b, rect)
	return range(4).any(func(i): return first[i] and second[i])

# Slopes down from an edge into the water, which is inside of outlines and outside of islands
static func _add_banks(network: Dictionary, outline: PackedVector2Array, is_inside: bool, merged: Dictionary, rect: Rect2, scale: float):
	var count = outline.size()
	var turn = 1.0 if (Geometry.polygon_area(outline) > 0) == is_inside else -1.0
	var feet = PackedVector2Array()
	for i in range(count):
		var p = outline[i]
		var before = (p-outline[i-1]).normalized()
		var after = (outline[(i+1)%count]-p).normalized()
		var normal = turn*Vector2(-(before+after).y, (before+after).x).normalized()
		if normal == Vector2.ZERO:
			normal = turn*Vector2(-after.y, after.x)
		normal /= max(0.5, normal.dot(turn*Vector2(-after.y, after.x)))
		# Banks meet those of the next tile on the border
		var sides = _sides_at(p, rect)
		if sides[0] or sides[1]:
			normal = Vector2(0, signf(normal.y))
		elif sides[2] or sides[3]:
			normal = Vector2(signf(normal.x), 0)
		var width = BANK if _is_water(p+2.5*BANK*scale*normal, merged) else NARROW_BANK
		feet.append(p+width*scale*normal)
	for i in range(count):
		var next = (i+1)%count
		if !_on_border(outline[i], outline[next], rect):
			_add_bank(network, outline[i], outline[next], feet[i], feet[next], scale)

static func _add_bank(network: Dictionary, a: Vector2, b: Vector2, a_foot: Vector2, b_foot: Vector2, scale: float):
	var low = -(DEPTH+DIP)*scale
	var corners = [ Vector3(a.x, 0, a.y), Vector3(b.x, 0, b.y), Vector3(b_foot.x, low, b_foot.y), Vector3(a_foot.x, low, a_foot.y) ]
	_add_triangle(network.water_faces, corners[0], corners[1], corners[2])
	_add_triangle(network.water_faces, corners[0], corners[2], corners[3])
	network.shores.append(PackedVector2Array([ a, b, b_foot, a_foot ]))

static func _is_water(p: Vector2, merged: Dictionary) -> bool:
	return merged.outlines.any(func(outline): return Geometry2D.is_point_in_polygon(p, outline)) and !merged.islands.any(func(island): return Geometry2D.is_point_in_polygon(p, island))

# Fills the part of an outline that lies in water, with banks along some of its edges
static func _add_mound(network: Dictionary, outline: PackedVector2Array, edges: Array, merged: Dictionary, boxes: Array, scale: float):
	if outline.size() < 3:
		return
	var box = Cuttings._box(outline)
	var is_wet = false
	for i in range(boxes.size()):
		if !boxes[i].intersects(box):
			continue
		for part in Geometry2D.intersect_polygons(outline, merged.outlines[i]):
			if !Geometry2D.is_polygon_clockwise(part) and abs(Geometry.polygon_area(part)) > 0.01:
				is_wet = true
				_add_flat(network.water_faces, part, 0.0)
				network.shores.append(part)
	if !is_wet:
		return
	var turn = -1.0 if Geometry.polygon_area(outline) > 0 else 1.0
	for i in edges:
		var a = outline[i]
		var b = outline[(i+1)%outline.size()]
		if a.distance_squared_to(b) < 0.0001 or !(_is_water(a, merged) or _is_water(b, merged) or _is_water(0.5*(a+b), merged)):
			continue
		var normal = turn*Vector2(-(b-a).y, (b-a).x).normalized()
		_add_bank(network, a, b, a+0.5*BANK*scale*normal, b+0.5*BANK*scale*normal, scale)
