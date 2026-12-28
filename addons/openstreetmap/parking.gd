extends RefCounted

# Collects the parking lots and spaces of a tile, assumes spaces along the aisles of lots without mapped ones, and leaves out parking inside or on top of buildings

const BuildingParts = preload("res://addons/openstreetmap/building_parts.gd")
const Geometry = preload("res://addons/openstreetmap/global/geometry.gd")
const RoadNetwork = preload("res://addons/openstreetmap/road_network.gd")

const Lanes = preload("res://addons/openstreetmap/thirdparty/osm2lanes/lanes.gd")

# These are in meters
const SPACE_WIDTH = 2.7
const SPACE_DEPTHS = [ 5.2, 4.4 ]
const ACCESS_WIDTH = 1.5
const SIGN_SPACE = 0.4
const MAX_DISABLED = 20
# Strokes of a wheelchair from the top left corner, with one as its full width and height
const SYMBOL = [
	[ 0.36, 0.03, 0.36, 0.11 ], [ 0.38, 0.2, 0.42, 0.55, 0.72, 0.55, 0.85, 0.88, 0.97, 0.84 ], [ 0.4, 0.35, 0.67, 0.35 ],
	[ 0.26, 0.46, 0.17, 0.57, 0.14, 0.69, 0.18, 0.83, 0.28, 0.93, 0.42, 0.97, 0.56, 0.93, 0.66, 0.83, 0.7, 0.74 ],
]
const BARE_SERVICES = [ "driveway", "drive-through", "emergency_access", "alley" ]

const OPEN_KINDS = [ "surface", "street_side", "lane", "layby", "on_kerb", "half_on_kerb" ]

static func build(ways: Dictionary, relations: Array, nodes: Dictionary, rect: Rect2, scale: float) -> Dictionary:
	var result = { lots = [ ], spaces = [ ], space_lines = PackedVector2Array(), access_aisles = [ ], parking_signs = [ ] }
	var shapes = [ ]
	var mapped = [ ]
	for relation in relations:
		if _is_lot(relation.tags):
			var members = relation.members.filter(func(member): return ways.has(member.id))
			var outer = members.filter(func(member): return member.role != "inner").map(func(member): return ways[member.id].refs)
			var inner = members.filter(func(member): return member.role == "inner").map(func(member): return ways[member.id].refs)
			var holes = BuildingParts.assemble_rings(inner)
			for ring in BuildingParts.assemble_rings(outer):
				_add_lot(result.lots, shapes, ring, holes, relation.tags, nodes, rect, scale)
	for id in ways:
		var way = ways[id]
		if way.refs.size() < 4 or way.refs[0] != way.refs[-1]:
			continue
		if _is_lot(way.tags):
			_add_lot(result.lots, shapes, way.refs, [ ], way.tags, nodes, rect, scale)
		elif way.tags.get("amenity", "") == "parking_space" and _is_outside(way.tags):
			var points = _ring(way.refs, nodes, scale)
			if points.size() < 3:
				continue
			var space = { points = points, disabled = way.tags.get("parking_space", "") == "disabled" or way.tags.get("wheelchair", "") == "designated" }
			mapped.append(space)
			if rect.has_point(_center(points)):
				result.spaces.append(space)
	for shape in shapes:
		# Mappers often add only the disabled spaces, and the rest of the lot still needs some
		var inside = mapped.filter(func(space): return Geometry2D.is_point_in_polygon(_center(space.points), shape.polygon))
		var taken = inside.map(func(space): return space.points)
		var around = null
		if inside.any(func(space): return space.disabled and rect.has_point(_center(space.points))) or inside.all(func(space): return space.disabled):
			around = _surroundings(shape, ways, nodes, scale)
		if inside.all(func(space): return space.disabled):
			var assumed = _add_assumed_spaces(result.space_lines, taken, shape, around, rect, scale)
			if inside.is_empty():
				_choose_disabled(result, assumed, shape, around, rect, scale)
		for space in inside:
			if space.disabled and space.points.size() == 4 and rect.has_point(_center(space.points)):
				_furnish(result, space, taken, shape, around, scale)
	return result

static func _is_outside(tags) -> bool:
	return tags.get("location", "") != "underground" and tags.get("indoor", "no") == "no" and int(tags.get("layer", "0")) >= 0

static func _is_lot(tags) -> bool:
	return tags.get("amenity", "") == "parking" and tags.get("parking", "surface") in OPEN_KINDS and tags.get("building", "no") == "no" and !tags.has("building:part") and _is_outside(tags)

static func _ring(refs, nodes, scale) -> PackedVector2Array:
	var points = PackedVector2Array()
	for p in BuildingParts.simplify_ring(refs, nodes, scale):
		points.append(p*scale)
	return points

static func _center(points) -> Vector2:
	var sum = Vector2.ZERO
	for p in points:
		sum += p
	return sum/points.size()

# Every tile draws its own area, and the tile of the first node also covers tiles that don't know the lot
static func _add_lot(lots, shapes, refs, hole_refs, tags, nodes, rect, scale):
	var polygon = _ring(refs, nodes, scale)
	if polygon.size() < 3 or Geometry.polygon_has_problems(polygon) > 0:
		return
	var holes = hole_refs.map(func(hole): return _ring(hole, nodes, scale)).filter(func(hole): return hole.size() > 2)
	var size = rect.size.x
	var known = { }
	for ref in refs:
		known[RoadNetwork._tile_of(nodes[ref], size)] = true
	var first = RoadNetwork._tile_of(nodes[refs[0]], size)
	var bounds = Rect2(polygon[0], Vector2.ZERO)
	for p in polygon:
		bounds = bounds.expand(p)
	shapes.append({ polygon = polygon, holes = holes, bounds = bounds, known = known, first = first, disabled = _disabled_count(tags) })
	var from = RoadNetwork._tile_of(bounds.position, size)
	var to = RoadNetwork._tile_of(bounds.end, size)
	var pieces = [ ]
	for x in range(from.x, to.x+1):
		for y in range(from.y, to.y+1):
			var tile = Vector2i(x, y)
			if tile != Vector2i.ZERO and (known.has(tile) or first != Vector2i.ZERO):
				continue
			var corner = size*Vector2(tile)
			var square = PackedVector2Array([ corner, corner+Vector2(size, 0), corner+Vector2(size, size), corner+Vector2(0, size) ])
			for part in Geometry2D.intersect_polygons(polygon, square):
				pieces.append_array(Geometry.polygon_pieces(part, holes))
	if !pieces.is_empty():
		lots.append({ pieces = pieces, surface = RoadNetwork.surface_of(tags, "") })

static func _disabled_count(tags) -> int:
	var value = tags.get("capacity:disabled", "")
	return clampi(int(value), 0, MAX_DISABLED) if value.is_valid_int() else int(value == "yes")

# Turns the corners of a space so that the first two are where cars drive in, and finds that side with the closest road
static func _from_front(points, obstacles) -> PackedVector2Array:
	var center = _center(points)
	var toward = Vector2.ZERO
	var nearest = INF
	for obstacle in obstacles:
		var closest = Geometry2D.get_closest_point_to_segment(center, obstacle.from, obstacle.to)
		if closest.distance_squared_to(center) < nearest:
			nearest = closest.distance_squared_to(center)
			toward = closest-center
	var first = 0 if points[0].distance_to(points[1]) < points[1].distance_to(points[2]) else 1
	if (0.5*(points[first]+points[first+1])-center).dot(toward) < 0:
		first += 2
	return PackedVector2Array(range(4).map(func(i): return points[(first+i)%4]))

# Adds what a mapped disabled space needs where there's room, which is a striped aisle beside it and a sign at its end
static func _furnish(result, space, taken, lot, around, scale):
	space.points = _from_front(space.points, around.obstacles)
	var p = space.points
	for side in [ [ p[1], p[2], p[1]-p[0] ], [ p[0], p[3], p[0]-p[1] ] ]:
		var out = side[2].normalized()*scale
		var aisle = PackedVector2Array([ side[0], side[0]+ACCESS_WIDTH*out, side[1]+ACCESS_WIDTH*out, side[1] ])
		var middle = _center(aisle)
		if _fits(PackedVector2Array(Array(aisle).map(func(q): return middle+0.94*(q-middle))), taken, lot, around.obstacles, around.buildings):
			taken.append(aisle)
			result.access_aisles.append(aisle)
			break
	_add_sign(result, p, taken, around, scale)

static func _add_sign(result, p, taken, around, scale):
	var back = (p[3]-p[0]).normalized()
	var position = 0.5*(p[2]+p[3])+SIGN_SPACE*scale*back
	if taken.any(func(polygon): return Geometry2D.is_point_in_polygon(position, polygon)) or around.buildings.any(func(polygon): return Geometry2D.is_point_in_polygon(position, polygon)):
		return
	if around.obstacles.any(func(road): return Geometry2D.get_closest_point_to_segment(position, road.from, road.to).distance_to(position) < road.half_width+0.3*scale):
		return
	result.parking_signs.append({ kind = "disabled_parking", position = position, direction = back, height = 0.0 })

# Every tile chooses the same spaces of a lot, which are those closest to a building, and pairs share the aisle between them
static func _choose_disabled(result, assumed, lot, around, rect, scale):
	if lot.disabled == 0 or assumed.is_empty():
		return
	for space in assumed:
		var center = _center(space.points)
		space.distance = around.buildings.map(func(polygon): return _distance_to(center, polygon)).reduce(func(a, b): return min(a, b), INF)
	assumed.sort_custom(func(a, b): return a.distance < b.distance)
	var find = func(space, step): return assumed.filter(func(other): return other.row == space.row and other.index == space.index+step and !other.has("use"))
	var left = lot.disabled
	for space in assumed:
		if left == 0:
			break
		if space.has("use"):
			continue
		space.use = "disabled"
		left -= 1
		for step in [ 1, -1 ]:
			var aisle = find.call(space, step)
			if aisle.is_empty():
				continue
			aisle[0].use = "aisle"
			var partner = find.call(space, 2*step)
			if left > 0 and !partner.is_empty():
				partner[0].use = "disabled"
				left -= 1
			break
	var chosen = assumed.filter(func(space): return space.has("use"))
	var taken = assumed.map(func(space): return space.points)
	for i in range(result.space_lines.size()-2, -1, -2):
		var middle = 0.5*(result.space_lines[i]+result.space_lines[i+1])
		if chosen.any(func(space): return _distance_to(middle, space.points) < 0.3*scale):
			result.space_lines.remove_at(i+1)
			result.space_lines.remove_at(i)
	for space in chosen:
		if !_is_own(_center(space.points), lot, rect):
			continue
		if space.use == "aisle":
			result.access_aisles.append(space.points)
		else:
			result.spaces.append({ points = space.points, disabled = true })
			_add_sign(result, space.points, taken, around, scale)

static func _distance_to(point: Vector2, polygon) -> float:
	var nearest = INF
	for i in range(polygon.size()):
		nearest = min(nearest, Geometry2D.get_closest_point_to_segment(point, polygon[i-1], polygon[i]).distance_to(point))
	return nearest

static func _is_own(point: Vector2, lot, rect: Rect2) -> bool:
	var tile = RoadNetwork._tile_of(point, rect.size.x)
	return tile == Vector2i.ZERO or (lot.first == Vector2i.ZERO and !lot.known.has(tile))

# Lists the aisles that lead through a lot, all roads around it and its buildings
static func _surroundings(lot, ways, nodes, scale) -> Dictionary:
	var aisles = [ ]
	var obstacles = [ ]
	var buildings = [ ]
	for way in ways.values():
		var highway = way.tags.get("highway", "")
		var is_building = way.tags.get("building", "no") != "no" and way.refs[0] == way.refs[-1]
		if (highway == "" or highway in RoadNetwork.HIDDEN or way.tags.get("tunnel", "no") == "yes") and !is_building or way.refs.size() < 2:
			continue
		var points = RoadNetwork._points(way.refs, nodes)
		var bounds = Rect2(points[0], Vector2.ZERO)
		for p in points:
			bounds = bounds.expand(p)
		if !bounds.grow(0.1).intersects(lot.bounds):
			continue
		if is_building:
			if points.size() > 3:
				buildings.append(points)
			continue
		var edges = RoadNetwork.lane_bounds(Lanes.parse(way.tags, false), way.tags, scale, false)
		var half_width = max(-edges[0], edges[-1])
		for i in range(points.size()-1):
			obstacles.append({ from = points[i], to = points[i+1], half_width = half_width })
		if highway == "service" and !(way.tags.get("service", "") in BARE_SERVICES) and int(way.tags.get("layer", "0")) == 0:
			aisles.append({ points = points, half_width = half_width })
	return { aisles = aisles, obstacles = obstacles, buildings = buildings }

# Lines up spaces on both sides of the aisles, and adds the lines between them as pairs of points
static func _add_assumed_spaces(lines, spaces, lot, around, rect, scale) -> Array:
	var result = [ ]
	var row = 0
	for aisle in around.aisles:
		var first = 0
		while first < aisle.points.size()-1:
			var last = first+1
			while last < aisle.points.size()-1 and _is_straight(aisle.points, first, last+1, 0.3*scale):
				last += 1
			for side in [ -1.0, 1.0 ]:
				_add_row(lines, spaces, result, row, aisle.points[first], aisle.points[last], side, aisle.half_width, lot, around, rect, scale)
				row += 1
			first = last
	return result

static func _is_straight(points, first, last, tolerance) -> bool:
	for i in range(first+1, last):
		if Geometry2D.get_closest_point_to_segment(points[i], points[first], points[last]).distance_to(points[i]) > tolerance:
			return false
	return true

static func _add_row(lines, spaces, result, row, from, to, side, half_width, lot, around, rect, scale):
	var width = SPACE_WIDTH*scale
	var length = from.distance_to(to)
	var count = int(length/width)
	var along = (to-from).normalized()
	var out = side*RoadNetwork._normal(along)
	var start = from+0.5*(length-count*width)*along+half_width*out
	# Depths of the spaces in this row, with zero where nothing fits
	var depths = [ ]
	for i in range(count):
		var depth = 0.0
		for candidate in SPACE_DEPTHS:
			var a = start+(i+0.03)*width*along
			var b = start+(i+0.97)*width*along
			var space = PackedVector2Array([ a, b, b+candidate*scale*out, a+candidate*scale*out ])
			if _fits(space, spaces, lot, around.obstacles, around.buildings):
				depth = candidate*scale
				var corner = start+i*width*along
				result.append({ row = row, index = i, points = PackedVector2Array([ corner, corner+width*along, corner+width*along+depth*out, corner+depth*out ]) })
				spaces.append(space)
				break
		depths.append(depth)
	depths.append(0.0)
	for i in range(count+1):
		var before = depths[i-1]
		var after = depths[i]
		# A single space between two obstacles is more likely to be a gap
		if max(before, after) == 0 or (i > 0 and after == 0 and depths[i-2] == 0) or (before == 0 and depths[(i+1)%(count+1)] == 0):
			continue
		var point = start+i*width*along
		if _is_own(point, lot, rect):
			lines.append(point)
			lines.append(point+max(before, after)*out)

static func _fits(space, spaces, lot, obstacles, buildings) -> bool:
	var center = 0.25*(space[0]+space[1]+space[2]+space[3])
	for p in space:
		if !Geometry2D.is_point_in_polygon(p, lot.polygon):
			return false
	for polygon in lot.holes+buildings:
		if Geometry2D.is_point_in_polygon(center, polygon) or !Geometry2D.intersect_polygons(space, polygon).is_empty():
			return false
	var radius = center.distance_to(space[0])
	for obstacle in obstacles:
		if Geometry2D.get_closest_point_to_segment(center, obstacle.from, obstacle.to).distance_to(center) > radius+obstacle.half_width:
			continue
		if Geometry2D.is_point_in_polygon(obstacle.from, space):
			return false
		for i in range(4):
			var closest = Geometry2D.get_closest_points_between_segments(space[i-1], space[i], obstacle.from, obstacle.to)
			if closest[0].distance_to(closest[1]) < obstacle.half_width-0.05:
				return false
	for other in spaces:
		if other[0].distance_to(space[0]) < 4.0*radius and !Geometry2D.intersect_polygons(space, other).is_empty():
			return false
	return true
