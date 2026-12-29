extends RefCounted

# Gives parking garages floors and ramps to drive on, and turns underground parking areas beside a street tunnel into rooms.
# Garages that no driveway leads into and small ones keep their plain walls

const Geometry = preload("res://addons/openstreetmap/global/geometry.gd")
const Kinds = preload("res://addons/openstreetmap/building_kinds.gd")
const Cuttings = preload("res://addons/openstreetmap/cuttings.gd")

# These are in meters
const FLOOR_HEIGHT = 3.0
const SLAB = 0.3
const PARAPET = 1.0
const WALL = 0.2
const COLUMN = 0.5
const COLUMN_SPACING = 9.0
const RAMP_WIDTH = 5.5
# Free room at both ends of a ramp to turn
const TURN = 6.5
# Rise per meter of ramps, where shorter garages get the steeper one
const RAMP_SLOPES = [ 0.13, 0.16, 0.2 ]
const STALL = Vector2(2.7, 5.0)
const AISLE = 6.5
const LINE_WIDTH = 0.1
# Driveways that end this close to a wall lead into the garage
const REACH = 3.0
# Driveways to upper floors start to climb this far from the middle of the street
const STREET = 6.0
const MIN_AREA = 350.0
# Garages on steeper ground get a level floor, and the hill inside their walls goes away
const MAX_DROP = 1.5
# Entrances this far above a floor get a short ramp down to it
const MAX_RISE = 0.6
# Floors may move apart or together this far when that brings one of them to another entrance
const FLOOR_RANGE = [ 2.6, 3.7 ]
# Hills reach this far above the roof of a garage at most
const MAX_BURIED = 2.0
# Walls on a slope get pieces of this length
const WALL_STEP = 3.0
# Lowest ceiling of an underground room
const MIN_ROOM = 2.4
const CELL = 8.0
# Lies below the street that runs through a room
const SINK = 0.03
# The zero alpha tells the road shader to draw plain concrete
const FLOOR_COLOR = Color(0.47, 0.46, 0.45, 0.0)
const CEILING_COLOR = Color(0.55, 0.54, 0.52, 0.0)
const LINE_COLOR = Color(0.9, 0.9, 0.9, 0.0)

static func _level(tags: Dictionary) -> int:
	for key in [ "layer", "level" ]:
		if tags.get(key, "").is_valid_float() and float(tags[key]) != 0:
			return int(float(tags[key]))
	return 0

static func _outline(way: Dictionary, nodes: Dictionary) -> PackedVector2Array:
	return PackedVector2Array(way.refs.slice(1).map(func(ref): return nodes[ref]))

# Raises the driveways that climb to a garage above the ground in the elevations, and returns the ids of aisles on upper floors, which the floors of a garage replace
static func raise_driveways(elevations: Dictionary, ways: Dictionary, nodes: Dictionary, scale: float, terrain) -> Dictionary:
	var aisles = { }
	var service = ways.values().filter(func(way): return way.tags.get("highway", "") == "service" and way.refs.size() > 1)
	var upper = service.filter(func(way): return _level(way.tags) > 0 and way.tags.get("bridge", "no") == "no")
	for garage in ways.values() if !upper.is_empty() else [ ]:
		if garage.refs.size() < 4 or garage.refs[0] != garage.refs[-1] or Kinds.kind_of(garage.tags, garage.tags.get("building", "no")) != Kinds.PARKING:
			continue
		var outline = _outline(garage, nodes)
		var refs = { }
		for way in upper:
			if way.refs.any(func(ref): return Geometry2D.is_point_in_polygon(nodes[ref], outline)):
				aisles[way.id] = true
				for ref in way.refs:
					refs[ref] = true
		var bottom = int(garage.tags.get("building:min_level", "0"))
		for way in service if bottom > 0 else [ ]:
			if aisles.has(way.id) or way.tags.get("tunnel", "no") != "no" or refs.has(way.refs[0]) == refs.has(way.refs[-1]):
				continue
			elevations[way.id] = _climb(way.refs.map(func(ref): return nodes[ref]), refs.has(way.refs[-1]), bottom*FLOOR_HEIGHT, scale, terrain)
	return aisles

# Returns a profile that starts flat across half of the street and then climbs evenly. Heights are in meters above the ground
static func _climb(points: Array, is_upward: bool, height: float, scale: float, terrain) -> Dictionary:
	var result = { distances = PackedFloat32Array(), heights = PackedFloat32Array(), grounds = PackedFloat32Array(), is_bridge = false }
	var total = 0.0
	for i in range(1, points.size()):
		total += points[i-1].distance_to(points[i])
	var ground_at = func(p): return terrain.drawn_at(p)/scale if terrain != null else 0.0
	var top = height+ground_at.call(points[-1 if is_upward else 0])
	var flat = min(STREET*scale, 0.35*total)
	var foot = 0.0
	var before = 0.0
	for turn in range(2):
		before = 0.0
		for i in range(1, points.size()):
			var length = points[i-1].distance_to(points[i])
			var count = max(1, ceili(length/scale))
			for j in range(count+(1 if i == points.size()-1 else 0)):
				var p = points[i-1].lerp(points[i], float(j)/count)
				var at = before+length*j/count
				var climbed = at if is_upward else total-at
				# The first turn finds the ground where the climb starts
				if turn == 0:
					foot = ground_at.call(p) if abs(climbed-flat) < 0.6*scale else foot
					continue
				var ground = ground_at.call(p)
				result.distances.append(at)
				result.grounds.append(ground)
				result.heights.append(max(0.0, lerp(foot, top, inverse_lerp(flat, total-scale, climbed))-ground) if climbed > flat and climbed < total-scale else height if climbed > flat else 0.0)
			before += length
	return result

# Returns the floors of the rooms around street tunnels in the form that cuttings.gd takes, and stores the rooms in the network
static func add_rooms(network: Dictionary, ways: Dictionary, nodes: Dictionary, pieces: Array, rect: Rect2, scale: float, terrain) -> Array:
	network.rooms = [ ]
	var result = [ ]
	var streets = pieces.filter(func(piece): return piece.is_sunken)
	if streets.is_empty():
		return result
	for way in ways.values():
		if way.tags.get("amenity", "") != "parking" or way.tags.get("parking", "") != "underground" or way.refs.size() < 4 or way.refs[0] != way.refs[-1]:
			continue
		var outline = _outline(way, nodes)
		if !_box(outline).intersects(rect):
			continue
		var inside = streets.filter(func(piece): return Array(piece.positions).any(func(p): return Geometry2D.is_point_in_polygon(p, outline)))
		if inside.is_empty():
			continue
		var floors = [ ]
		for part in Geometry2D.intersect_polygons(outline, _corners(rect)):
			var box = _box(part)
			for x in range(floori(box.position.x/(CELL*scale)), ceili(box.end.x/(CELL*scale))):
				for y in range(floori(box.position.y/(CELL*scale)), ceili(box.end.y/(CELL*scale))):
					for cell in Geometry2D.intersect_polygons(part, _corners(Rect2(CELL*scale*Vector2(x, y), CELL*scale*Vector2.ONE))):
						var indices = Geometry2D.triangulate_polygon(cell)
						for i in range(0, indices.size(), 3):
							var points = PackedVector2Array([ cell[indices[i]], cell[indices[i+1]], cell[indices[i+2]] ])
							floors.append({ points = points, heights = PackedFloat32Array(Array(points).map(func(p): return _room_floor(p, inside, scale, terrain))), edges = [ ] })
		if floors.is_empty():
			continue
		result.append({ outline = outline, floors = floors })
		var streets_inside = [ ]
		var aisles = [ ]
		for piece in inside:
			if piece.level == 1:
				aisles.append_array(_aisle_rows(piece, scale))
			for i in range(piece.positions.size()-1):
				streets_inside.append(PackedVector2Array([ piece.positions[i]+piece.bounds[i][0]*piece.offsets[i], piece.positions[i]+piece.bounds[i][-1]*piece.offsets[i], piece.positions[i+1]+piece.bounds[i+1][-1]*piece.offsets[i+1], piece.positions[i+1]+piece.bounds[i+1][0]*piece.offsets[i+1] ]))
		var lines = [ ]
		for line in _stall_lines(outline, streets_inside, scale, [ ], aisles):
			if rect.has_point(0.5*(line[0]+line[1])):
				lines.append([ line[0], line[1], _room_floor(line[0], inside, scale, terrain), _room_floor(line[1], inside, scale, terrain) ])
		network.rooms.append({ floors = floors, lines = lines })
	return result

# Returns the edges of the straight parts of an aisle, with the direction away from it
static func _aisle_rows(piece, scale: float) -> Array:
	var rows = [ ]
	var first = 0
	while first < piece.positions.size()-1:
		var last = first+1
		while last < piece.positions.size()-1 and range(first+1, last+1).all(func(i): return Geometry2D.get_closest_point_to_segment(piece.positions[i], piece.positions[first], piece.positions[last+1]).distance_to(piece.positions[i]) < 0.3*scale):
			last += 1
		var along = piece.positions[first].direction_to(piece.positions[last])
		for side in [ 0, -1 ]:
			var out = (1.0 if side == -1 else -1.0)*Vector2(-along.y, along.x)
			var width = max(abs(piece.bounds[first][side]), abs(piece.bounds[last][side]))+0.1*scale
			rows.append([ piece.positions[first]+width*out, piece.positions[last]+width*out, out, false ])
		first = last
	return rows

# Floors have the height of the street at its closest point, and stay low enough where the ground above falls. Counts from the ground
static func _room_floor(p: Vector2, streets: Array, scale: float, terrain) -> float:
	var best = INF
	var height = 0.0
	for piece in streets:
		for i in range(piece.positions.size()-1):
			var closest = Geometry2D.get_closest_point_to_segment(p, piece.positions[i], piece.positions[i+1])
			if closest.distance_squared_to(p) < best:
				best = closest.distance_squared_to(p)
				var t = inverse_lerp(0.0, max(piece.positions[i].distance_to(piece.positions[i+1]), 0.001), piece.positions[i].distance_to(closest))
				height = lerp(piece.heights[i], piece.heights[i+1], t)+(terrain.drawn_at(closest) if terrain != null else 0.0)
	return min(height-(terrain.drawn_at(p) if terrain != null else 0.0)-SINK*scale, -(Cuttings.SLAB+MIN_ROOM)*scale)

static func room_ceiling(height: float, scale: float) -> float:
	return min(-Cuttings.SLAB*scale, height+Cuttings.ROOM*scale)

# Opens the garages that a driveway leads into, which other nodes find by building.is_open and draw from network.garages
static func build(network: Dictionary, pieces: Array, buildings: Array, rect: Rect2, scale: float, terrain):
	network.garages = [ ]
	for building in buildings:
		if building.kind != Kinds.PARKING or !building.holes.is_empty() or building.eave-building.bottom < 0.9*FLOOR_HEIGHT*scale or abs(Geometry.polygon_area(building.points)) < MIN_AREA*scale*scale:
			continue
		var garage = _plan(pieces, building, buildings, rect, scale, terrain)
		if garage != null:
			building.is_open = true
			building.is_level = garage.is_level
			network.garages.append(garage)
			if garage.is_level:
				_end_driveways(network, pieces, garage.outline)

static func _plan(pieces: Array, building: Dictionary, buildings: Array, rect: Rect2, scale: float, terrain):
	var outline = building.points
	if Geometry2D.is_polygon_clockwise(outline):
		outline = outline.duplicate()
		outline.reverse()
	var ground_at = func(p): return terrain.drawn_at(p) if terrain != null else 0.0
	var first = roundi(building.bottom/(FLOOR_HEIGHT*scale))
	var entrances = _find_entrances(pieces, outline, first > 0, scale)
	if entrances.is_empty():
		return null
	var base = building.get("base", 0.0)
	var levels = max(1, roundi((building.eave-building.bottom)/(FLOOR_HEIGHT*scale)))
	var height = (building.eave-building.bottom)/levels
	var is_level = false
	if first > 0:
		var entrance = entrances[0]
		base = entrance.height+ground_at.call(entrance.point)-building.bottom
	else:
		var grounds = Array(outline).map(ground_at)
		if grounds.max()-grounds.min() > MAX_DROP*scale:
			# Every tile only opens its own ground, and streets through a building need it
			if !Array(outline).all(func(p): return rect.has_point(p)) or _has_street(pieces, outline):
				return null
			var fit = _fit_floors(entrances, grounds, levels, height, ground_at, scale)
			if fit == null:
				return null
			is_level = true
			base = fit.base-building.bottom
			height = fit.height
			entrances = fit.entrances
	var others = buildings.filter(func(other): return !is_same(other, building) and other.eave > building.bottom+scale and _box(other.points).intersects(_box(outline))).map(func(other): return other.points)
	var blocked = others.filter(func(other): return Geometry2D.intersect_polygons(other, outline).any(func(part): return abs(Geometry.polygon_area(part)) > scale*scale))
	var ways_in = entrances.map(func(entrance): return _corners_along(entrance.point, entrance.inward, 0.5*entrance.width, 0.0, TURN*scale))
	var ramp = _place_ramp(outline, blocked+ways_in, scale)
	if ramp == null and first == 0:
		return null
	var has_ground = first == 0 and !is_level
	return {
		outline = outline, is_level = is_level, has_ground = has_ground, floors = levels if ramp != null else 0, height = height, bottom = base+building.bottom, ramp = ramp, entrances = entrances, color = Color(building.wall_color, 0.0),
		grounds = Array(outline).map(ground_at) if has_ground else [ ], hills = _hills(outline, ground_at, scale) if is_level else [ ], ramp_ground = ground_at.call(ramp[0]) if ramp != null and has_ground else base+building.bottom, lines = _stall_lines(outline, blocked+ways_in+([ _corners_along(ramp[0]-TURN*scale*ramp[1], ramp[1], (0.5*RAMP_WIDTH+0.3)*scale, 0.0, ramp[2]+2.0*TURN*scale) ] if ramp != null else [ ]), scale, blocked+([ _corners_along(ramp[0], ramp[1], (0.5*RAMP_WIDTH+0.3)*scale, 0.0, ramp[2]) ] if ramp != null else [ ])),
	}

static func _has_street(pieces: Array, outline: PackedVector2Array) -> bool:
	return pieces.any(func(piece): return piece.level > 1 and !piece.is_bridge and Array(piece.positions).any(func(p): return Geometry2D.is_point_in_polygon(p, outline)))

# Picks the height of the lowest floor and the distance between floors that lead to most entrances, or returns null where the hill is too high.
# The entrances that remain know their floor and how far they are above it
static func _fit_floors(entrances: Array, grounds: Array, levels: int, height: float, ground_at: Callable, scale: float):
	var doors = entrances.map(func(entrance): return entrance.height+ground_at.call(entrance.point))
	var best = null
	for base in doors:
		var heights = [ height ]
		for door in doors:
			for k in range(1, levels+1):
				if door-base > k*FLOOR_RANGE[0]*scale and door-base < k*FLOOR_RANGE[1]*scale:
					heights.append((door-base)/k)
		for distance in heights:
			if grounds.max() > base+levels*distance+MAX_BURIED*scale:
				continue
			var open = [ ]
			for i in range(doors.size()):
				var k = clampi(floori((doors[i]-base)/distance+0.02), 0, levels)
				var rise = doors[i]-base-k*distance
				if rise > -0.1*scale and rise < MAX_RISE*scale:
					open.append(entrances[i].merged({ floor = k, rise = max(rise, 0.0) }))
			if best == null or open.size() > best.entrances.size() or (open.size() == best.entrances.size() and base < best.base-0.01):
				best = { base = base, height = distance, entrances = open }
	return best

# Returns the distances and heights of the ground along every wall, for garages on a slope
static func _hills(outline: PackedVector2Array, ground_at: Callable, scale: float) -> Array:
	var result = [ ]
	for i in range(outline.size()):
		var a = outline[i]
		var b = outline[(i+1)%outline.size()]
		var count = max(1, ceili(a.distance_to(b)/(WALL_STEP*scale)))
		result.append(PackedFloat32Array(range(count+1).map(func(j): return ground_at.call(a.lerp(b, float(j)/count)))))
	return result

# Lets the driveways and paths of a garage with floors of its own end at its walls
static func _end_driveways(network: Dictionary, pieces: Array, outline: PackedVector2Array):
	var box = _box(outline)
	network.junctions = network.junctions.filter(func(junction): return junction.get("is_bridge", false) or !Geometry2D.is_point_in_polygon(junction.center, outline))
	for piece in pieces:
		if piece.is_bridge or piece.is_sunken or !_box(piece.positions).intersects(box):
			continue
		var is_inside = Array(piece.positions).map(func(p): return Geometry2D.is_point_in_polygon(p, outline))
		var ends = [ ]
		for i in range(piece.visible.size()):
			if is_inside[i] and is_inside[i+1]:
				piece.visible[i] = 0
			elif is_inside[i] != is_inside[i+1]:
				ends.append([ i+1, i ] if is_inside[i+1] else [ i, i+1 ])
		for end in ends:
			var from = piece.positions[end[1]]
			for i in range(outline.size()):
				var point = Geometry2D.segment_intersects_segment(from, piece.positions[end[0]], outline[i], outline[(i+1)%outline.size()])
				if point != null:
					var t = from.distance_to(point)/max(from.distance_to(piece.positions[end[0]]), 0.001)
					piece.positions[end[0]] = point
					piece.s[end[0]] = lerp(piece.s[end[1]], piece.s[end[0]], t)
					piece.heights[end[0]] = lerp(piece.heights[end[1]], piece.heights[end[0]], t)

# Returns where roads cross the outline or end right before it, with the direction into the garage
static func _find_entrances(pieces: Array, outline: PackedVector2Array, is_raised: bool, scale: float) -> Array:
	var result = [ ]
	var box = _box(outline).grow(REACH*scale)
	for piece in pieces:
		if piece.level < 1 or piece.is_sunken or !_box(piece.positions).intersects(box):
			continue
		var width = piece.bounds[0][-1]-piece.bounds[0][0]
		for i in range(outline.size()):
			var a = outline[i]
			var b = outline[(i+1)%outline.size()]
			var along = (b-a).normalized()
			var inward = Vector2(-along.y, along.x)
			for j in range(piece.positions.size()-1):
				var from = piece.positions[j]
				var to = piece.positions[j+1]
				var point = Geometry2D.segment_intersects_segment(a, b, from, to)
				var ahead = (to-from).normalized()
				if point == null:
					# The ends of a driveway reach a little farther
					for end in [ [ j == 0, from, -ahead ], [ j == piece.positions.size()-2, to, ahead ] ]:
						if end[0] and point == null:
							point = Geometry2D.segment_intersects_segment(a, b, end[1], end[1]+REACH*scale*end[2])
				if point == null or abs(ahead.dot(inward)) < 0.4:
					continue
				var height = lerp(piece.heights[j], piece.heights[j+1], clamp(inverse_lerp(0.0, from.distance_to(to), from.distance_to(point)), 0.0, 1.0))
				if (height > 2.0*scale) != is_raised or (!is_raised and abs(height) > 0.5*scale):
					continue
				if !result.any(func(other): return other.point.distance_to(point) < 2.0*scale):
					result.append({ point = point, inward = inward, width = max(width/max(abs(ahead.dot(inward)), 0.5)+1.5*scale, 5.0*scale), height = height })
	return result

# Returns the start, direction and length of a straight ramp beside the longest wall that has room for it, or null
static func _place_ramp(outline: PackedVector2Array, blocked: Array, scale: float):
	var inner = Geometry2D.offset_polygon(outline, -0.25*scale)
	if inner.size() != 1:
		return null
	var edges = range(outline.size())
	edges.sort_custom(func(a, b): return outline[a].distance_squared_to(outline[(a+1)%outline.size()]) > outline[b].distance_squared_to(outline[(b+1)%outline.size()]))
	for slope in RAMP_SLOPES:
		var length = FLOOR_HEIGHT/slope*scale
		for i in edges.slice(0, 4):
			var a = outline[i]
			var b = outline[(i+1)%outline.size()]
			var along = (b-a).normalized()
			var inward = Vector2(-along.y, along.x)
			for side in [ 0.5*RAMP_WIDTH+0.6, 0.5*RAMP_WIDTH+STALL.y+AISLE, 0.5*RAMP_WIDTH+STALL.y+2.0 ]:
				var free = a.distance_to(b)-length-2.0*TURN*scale
				for shift in [ 0.5, 0.25, 0.75, 0.05, 0.95 ] if free > 0 else [ ]:
					var start = a+along*(TURN*scale+shift*free)+side*scale*inward
					var room = _corners_along(start-TURN*scale*along, along, 0.5*RAMP_WIDTH*scale, 0.0, length+2.0*TURN*scale)
					# Cars need an aisle beside the ramp to get back to its start
					var with_aisle = [ 1, -1 ].any(func(k): return _is_free(_corners_along(start-(TURN-0.5)*scale*along+k*0.5*(RAMP_WIDTH+AISLE-1.5)*scale*inward, along, 0.5*(AISLE-1.5)*scale, 0.0, length+(2.0*TURN-1.0)*scale), inner[0], [ ]))
					if with_aisle and _is_free(room, inner[0], blocked):
						return [ start, along, length ]
	return null

static func _is_free(area: PackedVector2Array, outline: PackedVector2Array, blocked: Array) -> bool:
	return Geometry2D.clip_polygons(area, outline).is_empty() and !blocked.any(func(other): return !Geometry2D.intersect_polygons(area, other).is_empty())

# Fills a floor with parking spaces like a lot, and returns the lines between them. Rows start along the given aisles, then follow the walls and fill the middle, and every space has a free aisle in front.
# No space covers a blocked area, and solid ones also stay out of the aisles. Every row in aisles starts and ends at the edge of a street and has a direction away from it
static func _stall_lines(outline: PackedVector2Array, blocked: Array, scale: float, solid: Array = blocked, aisles: Array = [ ]) -> Array:
	var rows = aisles.duplicate()
	var edges = range(outline.size())
	var length_of = func(i): return outline[i].distance_to(outline[(i+1)%outline.size()])
	edges.sort_custom(func(a, b): return length_of.call(a) > length_of.call(b))
	var turn = 1.0 if !Geometry2D.is_polygon_clockwise(outline) else -1.0
	for i in edges:
		var a = outline[i]
		var b = outline[(i+1)%outline.size()]
		var inward = turn*Vector2(a.y-b.y, b.x-a.x).normalized()
		rows.append([ a+(WALL+0.05)*scale*inward, b+(WALL+0.05)*scale*inward, inward, true ])
	rows.append_array(_middle_rows(outline, edges[0], scale))
	var taken = { }
	var aisles_taken = { }
	var lines = [ ]
	for row in rows:
		var along = row[0].direction_to(row[1])
		var count = floori(row[0].distance_to(row[1])/(STALL.x*scale))
		var start = row[0]+0.5*(row[0].distance_to(row[1])-count*STALL.x*scale)*along
		var depth = STALL.y*scale*row[2]
		var is_used = [ ]
		for i in range(count):
			var from = start+(i+0.04)*STALL.x*scale*along
			var to = start+(i+0.96)*STALL.x*scale*along
			var stall = PackedVector2Array([ from, to, to+depth, from+depth ])
			# Spaces along a wall open to the middle, and the others to their aisle
			var front = 0.95*AISLE*scale*row[2]
			var aisle = PackedVector2Array([ from+depth, to+depth, to+depth+front, from+depth+front ]) if row[3] else PackedVector2Array([ from-front, to-front, to, from ])
			var is_free = Array(stall).all(func(p): return Geometry2D.is_point_in_polygon(p, outline)) and Geometry2D.is_point_in_polygon(0.25*(aisle[0]+aisle[1]+aisle[2]+aisle[3]), outline)
			is_free = is_free and !_overlaps_any(stall, blocked) and !_overlaps_any(aisle, solid) and !_is_taken(stall, taken, scale) and !_is_taken(stall, aisles_taken, scale) and !_is_taken(aisle, taken, scale)
			is_used.append(is_free)
		for i in range(count):
			# A single space between two obstacles is more likely to be a gap
			if is_used[i] and !(i > 0 and is_used[i-1]) and !(i < count-1 and is_used[i+1]):
				is_used[i] = false
			if is_used[i]:
				var from = start+i*STALL.x*scale*along
				var to = from+STALL.x*scale*along
				var front = 0.95*AISLE*scale*row[2]
				_take(PackedVector2Array([ from, to, to+depth, from+depth ]), taken, scale)
				_take(PackedVector2Array([ from+depth, to+depth, to+depth+front, from+depth+front ]) if row[3] else PackedVector2Array([ from-front, to-front, to, from ]), aisles_taken, scale)
		for i in range(count+1):
			if (i < count and is_used[i]) or (i > 0 and is_used[i-1]):
				var from = start+i*STALL.x*scale*along
				lines.append([ from, from+depth ])
	return lines

# Returns double rows between the longest wall and the one across from it
static func _middle_rows(outline: PackedVector2Array, longest: int, scale: float) -> Array:
	var origin = outline[longest]
	var along = origin.direction_to(outline[(longest+1)%outline.size()])
	var across = Vector2(-along.y, along.x)
	var from = Vector2.INF
	var to = -Vector2.INF
	for p in outline:
		var local = Vector2((p-origin).dot(along), (p-origin).dot(across))
		from = from.min(local)
		to = to.max(local)
	# Both walls have a row and an aisle, and every double row needs one more aisle
	var free = to.y-from.y-(2.0*STALL.y+AISLE)*scale
	var module = (2.0*STALL.y+AISLE)*scale
	var count = floori(free/module)
	var rows = [ ]
	for i in range(count):
		var middle = 0.5*(from.y+to.y)+(i-0.5*(count-1))*free/count
		for side in [ -1.0, 1.0 ]:
			# Rows start at the aisle, and their spaces reach back to the middle
			var at = middle+side*STALL.y*scale
			rows.append([ origin+along*from.x+across*at, origin+along*to.x+across*at, -side*across, false ])
	return rows

# Areas are listed by squares of this size, in meters
const SQUARE = 9.0

static func _squares(area: PackedVector2Array, scale: float) -> Array:
	var box = _box(area)
	var result = [ ]
	for x in range(floori(box.position.x/(SQUARE*scale)), floori(box.end.x/(SQUARE*scale))+1):
		for y in range(floori(box.position.y/(SQUARE*scale)), floori(box.end.y/(SQUARE*scale))+1):
			result.append(Vector2i(x, y))
	return result

static func _take(area: PackedVector2Array, taken: Dictionary, scale: float):
	for square in _squares(area, scale):
		taken.get_or_add(square, [ ]).append(area)

static func _is_taken(area: PackedVector2Array, taken: Dictionary, scale: float) -> bool:
	return _squares(area, scale).any(func(square): return _overlaps_any(area, taken.get(square, [ ])))

# Neighbors in a row touch each other and don't count
static func _overlaps_any(area: PackedVector2Array, others: Array) -> bool:
	return others.any(func(other): return Geometry2D.intersect_polygons(area, other).any(func(part): return abs(Geometry.polygon_area(part)) > 0.05))

# Returns everything of a garage as flat shapes with points, normal, color and is_solid, where heights already include the ground
static func shapes(garage: Dictionary, scale: float, only_solid = false) -> Array:
	var result = [ ]
	var outline : PackedVector2Array = garage.outline
	var ramp = garage.ramp
	var hole = _corners_along(ramp[0], ramp[1], 0.5*RAMP_WIDTH*scale, 0.0, ramp[2]) if ramp != null else PackedVector2Array()
	for k in range(garage.floors+1):
		var height = garage.bottom+k*garage.height
		var has_ground = k == 0 and garage.has_ground
		var has_hole = k > 0 and ramp != null
		if !has_ground:
			for piece in Geometry.polygon_pieces(outline, [ hole ] if has_hole else [ ]):
				var indices = Geometry2D.triangulate_polygon(piece)
				for i in range(0, indices.size(), 3):
					var points = [ piece[indices[i]], piece[indices[i+1]], piece[indices[i+2]] ]
					_add(result, points.map(func(p): return _up(p, height)), Vector3.UP, FLOOR_COLOR, true)
					_add(result, points.map(func(p): return _up(p, height-SLAB*scale)), Vector3.DOWN, CEILING_COLOR, false)
		if garage.is_level:
			_add_hill_walls(result, garage, k, height, scale)
		else:
			_add_parapet(result, garage, k, height, has_ground, scale)
		if ramp != null and (!has_ground or garage.floors > 0):
			_add_ramp(result, garage, k, height, scale)
		# Lines on the ground belong to the lot below the garage
		for line in garage.lines if !has_ground and !only_solid else [ ]:
			var side = 0.5*LINE_WIDTH*scale*(line[1]-line[0]).normalized().orthogonal()
			_add(result, [ line[0]-side, line[0]+side, line[1]+side, line[1]-side ].map(func(p): return _up(p, height+0.03*scale)), Vector3.UP, LINE_COLOR, false)
	_add_columns(result, garage, scale)
	return result

static func _add_parapet(result: Array, garage: Dictionary, k: int, height: float, has_ground: bool, scale: float):
	var outline = garage.outline
	for i in range(outline.size()):
		var next = (i+1)%outline.size()
		var a = outline[i]
		var b = outline[next]
		var length = a.distance_to(b)
		if length < 0.01:
			continue
		var along = (b-a)/length
		var inward = Vector3(-along.y, 0, along.x)
		var gaps = [ ]
		if k == 0:
			for entrance in garage.entrances:
				if Geometry2D.get_closest_point_to_segment(entrance.point, a, b).distance_to(entrance.point) < 0.05*scale:
					gaps.append(Vector2((entrance.point-a).dot(along)-0.5*entrance.width, (entrance.point-a).dot(along)+0.5*entrance.width))
		gaps.sort_custom(func(x, y): return x.x < y.x)
		gaps.append(Vector2(length, length))
		var from = 0.0
		for gap in gaps:
			for part in [ [ from, min(gap.x, length), true ], [ max(from, gap.x), min(gap.y, length), false ] ]:
				if part[1]-part[0] < 0.01:
					continue
				var p = a+part[0]*along
				var q = a+part[1]*along
				var tops = [ height+PARAPET*scale, height+PARAPET*scale ]
				var bottoms = [ height-SLAB*scale, height-SLAB*scale ]
				if has_ground:
					# The lowest wall follows the ground
					for j in range(2):
						bottoms[j] = lerp(garage.grounds[i], garage.grounds[next], part[j]/length)-0.3*scale
						tops[j] = max(tops[j], bottoms[j]+(PARAPET+0.3)*scale)
				if !part[2]:
					if has_ground:
						continue
					tops = [ height, height ]
				var quad = [ _up(p, bottoms[0]), _up(q, bottoms[1]), _up(q, tops[1]), _up(p, tops[0]) ]
				_add(result, quad, -inward, garage.color, part[2])
				if part[2]:
					var back = quad.map(func(corner): return corner+WALL*scale*inward)
					_add(result, back, inward, garage.color, false)
					_add(result, [ quad[3], quad[2], back[2], back[3] ], Vector3.UP, garage.color, false)
			from = max(from, gap.y)

# Adds the walls of one floor in a garage on a slope. They keep out the hill where it's higher than the floor, and the lowest ones reach down to the ground
static func _add_hill_walls(result: Array, garage: Dictionary, k: int, height: float, scale: float):
	var outline = garage.outline
	var ceiling = height+garage.height-SLAB*scale if k < garage.floors else INF
	for i in range(outline.size()):
		var a = outline[i]
		var b = outline[(i+1)%outline.size()]
		var length = a.distance_to(b)
		if length < 0.01:
			continue
		var along = (b-a)/length
		var inward = Vector2(-along.y, along.x)
		var hills = garage.hills[i]
		var count = hills.size()-1
		var is_plain = Array(hills).all(func(ground): return ground < height and (k > 0 or ground > height-SLAB*scale))
		var cuts = [ 0.0, length ] if is_plain else range(count+1).map(func(j): return length*j/count)
		var doors = [ ]
		for entrance in garage.entrances:
			if entrance.floor == k and Geometry2D.get_closest_point_to_segment(entrance.point, a, b).distance_to(entrance.point) < 0.05*scale:
				var middle = (entrance.point-a).dot(along)
				doors.append([ max(middle-0.5*entrance.width, 0.0), min(middle+0.5*entrance.width, length), height+entrance.rise ])
				cuts.append_array(doors[-1].slice(0, 2))
				_add_threshold(result, entrance, height, scale)
		cuts.sort()
		for j in range(cuts.size()-1):
			if cuts[j+1]-cuts[j] < 0.01:
				continue
			var middle = 0.5*(cuts[j]+cuts[j+1])
			var door = null
			for other in doors:
				if middle > other[0] and middle < other[1]:
					door = other
			var tops = [ ]
			var bottoms = [ ]
			for at in [ cuts[j], cuts[j+1] ]:
				var place = clamp(at/length*count, 0.0, count)
				var ground = lerp(hills[mini(int(place), count)], hills[mini(int(place)+1, count)], place-int(place))
				bottoms.append(min(height-SLAB*scale, ground-0.3*scale) if k == 0 else height-SLAB*scale)
				tops.append(door[2] if door != null else min(max(height, ground)+PARAPET*scale, max(ceiling, height+PARAPET*scale)))
			var p = a+cuts[j]*along
			var q = a+cuts[j+1]*along
			var quad = [ _up(p, bottoms[0]), _up(q, bottoms[1]), _up(q, tops[1]), _up(p, tops[0]) ]
			_add(result, quad, Vector3(-inward.x, 0, -inward.y), garage.color, door == null)
			if door == null:
				var back = quad.map(func(corner): return corner+WALL*scale*Vector3(inward.x, 0, inward.y))
				_add(result, back, Vector3(inward.x, 0, inward.y), garage.color, false)
				_add(result, [ quad[3], quad[2], back[2], back[3] ], Vector3.UP, garage.color, false)

# Adds a short ramp from a driveway down to a floor
static func _add_threshold(result: Array, entrance: Dictionary, height: float, scale: float):
	if entrance.rise < 0.02*scale:
		return
	var side = 0.5*entrance.width*Vector2(-entrance.inward.y, entrance.inward.x)
	var end = entrance.point+TURN*scale*entrance.inward
	var high = height+entrance.rise
	_add(result, [ _up(entrance.point-side, high), _up(entrance.point+side, high), _up(end+side, height), _up(end-side, height) ], Vector3.UP, FLOOR_COLOR, true)
	for j in [ -1, 1 ]:
		_add(result, [ _up(entrance.point+j*side, height), _up(end+j*side, height), _up(entrance.point+j*side, high) ], j*Vector3(side.x, 0, side.y).normalized(), FLOOR_COLOR, false)

# Adds the ramp that goes up from a floor, and the railings around the opening where the ramp from below arrives
static func _add_ramp(result: Array, garage: Dictionary, k: int, height: float, scale: float):
	var start = garage.ramp[0]
	var along = garage.ramp[1]
	var end = start+garage.ramp[2]*along
	var side = 0.5*RAMP_WIDTH*scale*Vector2(-along.y, along.x)
	var has_hole = k > 0
	if k < garage.floors:
		var low = garage.ramp_ground if k == 0 else height
		var high = height+garage.height
		var top = [ _up(start-side, low), _up(start+side, low), _up(end+side, high), _up(end-side, high) ]
		_add(result, top, Vector3.UP, FLOOR_COLOR, true)
		if has_hole:
			_add(result, top.map(func(p): return p-Vector3(0, SLAB*scale, 0)), Vector3.DOWN, CEILING_COLOR, false)
		for j in [ -1, 1 ]:
			var from = _up(start+j*side, low)
			var to = _up(end+j*side, high)
			var out = j*Vector3(side.x, 0, side.y).normalized()
			var rise = Vector3(0, 0.8*scale, 0)
			# Ramps from the lowest floor stand on solid sides
			var foot = [ from-Vector3(0, SLAB*scale, 0), to-Vector3(0, SLAB*scale, 0) ] if has_hole else [ Vector3(from.x, min(low, height)-0.3*scale, from.z), Vector3(to.x, min(low, height)-0.3*scale, to.z) ]
			for normal in [ out, -out ]:
				_add(result, [ foot[0], foot[1], to+rise, from+rise ].map(func(p): return p+0.1*scale*(normal.dot(out)-1.0)*out), normal, garage.color, normal == out)
			_add(result, [ from+rise, to+rise, to+rise-0.2*scale*out, from+rise-0.2*scale*out ], Vector3.UP, garage.color, false)
		if !has_hole:
			var back = [ _up(end-side, min(low, height)-0.3*scale), _up(end+side, min(low, height)-0.3*scale), top[2], top[3] ]
			_add(result, back, Vector3(along.x, 0, along.y), garage.color, true)
	if has_hole:
		for j in [ -1, 1 ]:
			var from = _up(start+j*side, height-SLAB*scale)
			var to = _up(end+j*side, height-SLAB*scale)
			var out = j*Vector3(side.x, 0, side.y).normalized()
			var rise = Vector3(0, (SLAB+0.9)*scale, 0)
			for normal in [ out, -out ]:
				_add(result, [ from, to, to+rise, from+rise ].map(func(p): return p+0.1*scale*(normal.dot(out)+1.0)*out), normal, garage.color, normal == out)
			_add(result, [ from+rise, to+rise, to+rise+0.2*scale*out, from+rise+0.2*scale*out ], Vector3.UP, garage.color, false)
		var ahead = Vector3(along.x, 0, along.y)
		var is_top = k == garage.floors
		var guard = [ _up(start-side, height-SLAB*scale), _up(start+side, height-SLAB*scale), _up(start+side, height+(0.9*scale if is_top else 0.0)), _up(start-side, height+(0.9*scale if is_top else 0.0)) ]
		for normal in [ ahead, -ahead ] if is_top else [ ahead ]:
			_add(result, guard, normal, garage.color, is_top)
		_add(result, [ _up(end-side, height-SLAB*scale), _up(end+side, height-SLAB*scale), _up(end+side, height), _up(end-side, height) ], -ahead, garage.color, false)

static func _add_columns(result: Array, garage: Dictionary, scale: float):
	var outline = garage.outline
	var top = garage.bottom+garage.floors*garage.height
	for i in range(outline.size()):
		var next = (i+1)%outline.size()
		var length = outline[i].distance_to(outline[next])
		var along = outline[i].direction_to(outline[next])
		var inward = Vector2(-along.y, along.x)
		var count = max(1, roundi(length/(COLUMN_SPACING*scale)))
		if length < 2.0*scale:
			continue
		for j in range(count):
			var center = outline[i]+along*(length*j/count+0.5*COLUMN*scale)+0.5*COLUMN*scale*inward
			# Columns stand on all floors, and one in a doorway of any floor is in the way
			if garage.entrances.any(func(entrance): return entrance.point.distance_to(center) < 0.5*(entrance.width+COLUMN*scale)):
				continue
			var low = (lerp(garage.grounds[i], garage.grounds[next], float(j)/count)-0.3*scale) if garage.has_ground else garage.bottom
			for face in [ along, inward, -along, -inward ]:
				var side = 0.5*COLUMN*scale*Vector2(-face.y, face.x)
				var middle = center+0.5*COLUMN*scale*face
				_add(result, [ _up(middle-side, low), _up(middle+side, low), _up(middle+side, top), _up(middle-side, top) ], Vector3(face.x, 0, face.y), garage.color, true)

static func _add(result: Array, points: Array, normal: Vector3, color: Color, is_solid: bool):
	result.append({ points = points, normal = normal, color = color, is_solid = is_solid })

static func _up(p: Vector2, height: float) -> Vector3:
	return Vector3(p.x, height, p.y)

static func _corners(rect: Rect2) -> PackedVector2Array:
	return PackedVector2Array([ rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y) ])

# Returns a rectangle around a line that starts at a point
static func _corners_along(start: Vector2, along: Vector2, half_width: float, from: float, to: float) -> PackedVector2Array:
	var side = half_width*Vector2(-along.y, along.x)
	return PackedVector2Array([ start+from*along-side, start+to*along-side, start+to*along+side, start+from*along+side ])

static func _box(points: PackedVector2Array) -> Rect2:
	var box = Rect2(points[0], Vector2.ZERO)
	for p in points:
		box = box.expand(p)
	return box
