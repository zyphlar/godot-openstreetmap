extends RefCounted

# Makes room for roads that run through tunnels and buildings. These tunnels are tubes on the ground with the buildings on top, and cuttings.gd handles those below it

const Elevation = preload("res://addons/openstreetmap/elevation.gd")

# These are in meters, and the roof of a tunnel stays below the decks of the streets that cross it
const ROOF = Elevation.CLEARANCE-0.05
const CLEARANCE = 2.4
const CEILING = Elevation.CLEARANCE-0.25
const PATH_CEILING = Elevation.PATH_CLEARANCE
const EDGE = 0.3
# Has to match the levels in road_network.gd
const ROAD = 2
const THICKNESS = 0.4
# Lower buildings keep their walls, and roads that run this high pass over the ground floor
const MIN_HEIGHT = 2.3
const HIGH = 1.0
# Trains need this much room above the rails and on each side of the middle of the track
const RAIL_CEILING = 5.1
const RAIL_ROOM = 1.95
const PASSAGES = [ "building_passage", "covered" ]
# Overlaps smaller than this many square meters come from inaccurate maps
const MIN_OVERLAP = 3.0

static func is_passage(tags: Dictionary) -> bool:
	return tags.get("tunnel", "no") in PASSAGES or !(tags.get("covered", "no") in [ "no", "" ])

# Adds walls and ceilings to the network, cuts openings into the buildings and returns the footprints of all tunnels. Pass a function that returns how high a piece lies above the ground at a station and an offset to its right
static func build(network: Dictionary, pieces: Array, junctions: Dictionary, nodes: Dictionary, buildings: Array, scale: float, floor_at: Callable) -> Array:
	network.passage_walls = [ ]
	network.passage_ceilings = [ ]
	var tubes = [ ]
	var strips = { }
	for i in range(pieces.size()):
		if pieces[i].is_tunnel and !pieces[i].is_sunken:
			strips[i] = _strip(pieces[i], EDGE*scale)
			tubes.append_array(strips[i])
	for ref in junctions:
		if junctions[ref].all(func(end): return end.piece.is_tunnel and !end.piece.is_sunken):
			tubes.append(_junction_area(nodes[ref], junctions[ref], scale))
	# Garages with floors to drive on need no passages
	buildings = buildings.filter(func(building): return !building.get("is_open", false))
	for building in buildings:
		_raise(building, tubes, scale)
	_raise_attached(buildings, scale)
	for building in buildings:
		building.erase("is_raised")
	_add_tunnels(network, pieces, strips, scale, floor_at)
	if !buildings.is_empty():
		_cut_buildings(network, pieces, tubes, buildings, scale)
	return tubes

# Lists the areas between the stations of a piece in the order start left, start right, end right and end left
static func _strip(piece, extra: float) -> Array:
	var result = [ ]
	for i in range(piece.positions.size()-1):
		var quad = PackedVector2Array()
		for corner in [ [ i, 0 ], [ i, -1 ], [ i+1, -1 ], [ i+1, 0 ] ]:
			var offset = piece.bounds[corner[0]][corner[1]]
			quad.append(piece.positions[corner[0]]+(offset+(extra if corner[1] == -1 else -extra))*piece.offsets[corner[0]])
		result.append(quad)
	return result

static func _junction_area(center: Vector2, ends: Array, scale: float) -> PackedVector2Array:
	var points = PackedVector2Array([ center ])
	for end in ends:
		var piece = end.piece
		var i = 0
		var cut = piece.start_cut if end.at_start else piece.length-piece.end_cut
		while i < piece.s.size()-1 and piece.s[i] < cut-0.01:
			i += 1
		for side in [ 0, -1 ]:
			points.append(piece.positions[i]+(piece.bounds[i][side]+(EDGE if side == -1 else -EDGE)*scale)*piece.offsets[i])
	return Geometry2D.convex_hull(points).slice(1)

static func _area(polygon: PackedVector2Array) -> float:
	var sum = 0.0
	for i in range(polygon.size()):
		sum += polygon[i-1].cross(polygon[i])
	return 0.5*abs(sum)

static func _overlap(a: PackedVector2Array, b: PackedVector2Array) -> float:
	var sum = 0.0
	for polygon in Geometry2D.intersect_polygons(a, b):
		sum += _area(polygon)
	return sum

static func _box(points: PackedVector2Array) -> Rect2:
	var box = Rect2(points[0], Vector2.ZERO)
	for p in points:
		box = box.expand(p)
	return box

# Puts a building on the roof of the tunnel, and its ground floor becomes taller
static func _raise(building, tubes: Array, scale: float):
	building.is_raised = false
	var box = _box(building.points)
	for tube in tubes:
		if box.intersects(_box(tube)) and _overlap(tube, building.points) > MIN_OVERLAP*scale*scale:
			_move_up(building, scale)
			return

static func _move_up(building, scale: float, height: float = ROOF*scale):
	building.is_raised = true
	building.eave += height
	if building.bottom > 0.1:
		building.bottom += height
	else:
		building.rows += height/(3.0*scale)
	for ring in building.walls:
		for i in range(ring.tops.size()):
			ring.tops[i] += height
	for i in range(building.roof_vertices.size()):
		building.roof_vertices[i].y += height

# The other parts of a building go up together with the first one
static func _raise_attached(buildings: Array, scale: float):
	var queue = buildings.filter(func(building): return building.is_raised)
	while !queue.is_empty():
		var first = queue.pop_back()
		var box = _box(first.points)
		for other in buildings:
			if !other.is_raised and box.intersects(_box(other.points)) and _overlap(first.points, other.points) > MIN_OVERLAP*scale*scale:
				_move_up(other, scale)
				queue.append(other)

# Returns the parts of a line that no other road runs across
static func _outside(from: Vector2, to: Vector2, areas: Array) -> Array:
	var box = Rect2(from, Vector2.ZERO).expand(to)
	var lines = [ PackedVector2Array([ from, to ]) ]
	for area in areas:
		if !box.intersects(_box(area), true):
			continue
		var rest = [ ]
		for line in lines:
			rest.append_array(Geometry2D.clip_polyline_with_polygon(line, area))
		lines = rest
	return lines.filter(func(line): return line[0].distance_to(line[-1]) > 0.05)

# Lists the areas of all other roads near a piece that run at the ground
static func _areas_beside(piece, pieces: Array, scale: float) -> Array:
	var box = _box(piece.positions).grow(20.0*scale)
	var result = [ ]
	for other in pieces:
		if is_same(other, piece) or other.level < piece.level or !box.intersects(_box(other.positions).grow(10.0*scale)):
			continue
		var strip = _strip(other, 0.0)
		for i in range(strip.size()):
			if max(abs(other.heights[i]), abs(other.heights[i+1])) < HIGH*scale and box.intersects(_box(strip[i])):
				result.append(strip[i])
	return result

# Tunnels keep their height above the floor, which may be dug into a hill
static func _add_tunnels(network, pieces: Array, strips: Dictionary, scale: float, floor_at: Callable):
	for index in strips:
		var piece = pieces[index]
		if !piece.visible.has(1):
			continue
		var beside = _areas_beside(piece, pieces, scale)
		for i in range(piece.visible.size()):
			if !piece.visible[i]:
				continue
			var quad = strips[index][i]
			var floors = PackedFloat32Array([ [ i, 0 ], [ i, -1 ], [ i+1, -1 ], [ i+1, 0 ] ].map(func(corner): return floor_at.call(piece, corner[0], piece.bounds[corner[0]][corner[1]])))
			for side in [ [ 0, 3, 1 ], [ 1, 2, 0 ] ]:
				var from = quad[side[0]]
				var length = max(0.001, from.distance_to(quad[side[1]]))
				for line in _outside(from, quad[side[1]], beside):
					var ends = [ line[0], line[-1] ].map(func(p): return lerp(floors[side[0]], floors[side[1]], from.distance_to(p)/length))
					network.passage_walls.append({ from = line[0], to = line[-1], inward = (quad[side[2]]-from).normalized(), top = CEILING*scale, floors = PackedFloat32Array(ends), is_tunnel = true })
			network.passage_ceilings.append({ points = quad, height = CEILING*scale, floors = floors, is_tunnel = true })
	for junction in network.junctions:
		if !junction.is_tunnel or junction.is_covered:
			continue
		var beside = [ ]
		for piece in junction.pieces:
			beside.append_array(_strip(piece, 0.0))
		var area = PackedVector2Array()
		for i in range(junction.outline.size()):
			var from = junction.outline[i-1]
			var to = junction.outline[i]
			for line in _outside(from, to, beside):
				var inward = (to-from).orthogonal().normalized()
				network.passage_walls.append({ from = line[0], to = line[-1], inward = inward if inward.dot(junction.center-from) > 0 else -inward, top = CEILING*scale, is_tunnel = true })
			network.passage_ceilings.append({ points = PackedVector2Array([ junction.center, from, to ]), height = CEILING*scale, is_tunnel = true })

# Opens the walls wherever a road enters or leaves a building
static func _cut_buildings(network, pieces: Array, tubes: Array, buildings: Array, scale: float):
	var boxes = pieces.map(func(piece): return _box(piece.positions).grow(10.0*scale))
	for building in buildings:
		building.openings = [ ]
		if building.eave < MIN_HEIGHT*scale:
			continue
		var box = _box(building.points)
		for tube in tubes:
			if box.intersects(_box(tube)):
				for ring in [ building.points ]+building.holes:
					for i in range(ring.size()):
						for line in Geometry2D.intersect_polyline_with_polygon(PackedVector2Array([ ring[i-1], ring[i] ]), tube):
							building.openings.append({ from = line[0], to = line[-1], low = 0.0, high = ROOF*scale })
		for i in range(pieces.size()):
			if !pieces[i].is_tunnel and boxes[i].intersects(box):
				_cut_building(network, building, pieces[i], pieces, scale)

static func _cut_building(network, building, piece, pieces: Array, scale: float):
	var crossings = [ ]
	for ring in [ building.points ]+building.holes:
		for i in range(ring.size()):
			for j in range(piece.positions.size()-1):
				var point = Geometry2D.segment_intersects_segment(ring[i-1], ring[i], piece.positions[j], piece.positions[j+1])
				if point != null:
					crossings.append({ point = point, station = j })
	if crossings.is_empty():
		return
	# Driveways that end in a garage stop at its wall
	var is_inside = [ piece.points[0], piece.points[-1] ].any(func(point): return Geometry2D.is_point_in_polygon(point, building.points))
	if is_inside and !piece.is_passage and piece.level != ROAD:
		return
	var strip = _strip(piece, 0.0)
	var width = piece.base_bounds[-1]-piece.base_bounds[0]
	var ceiling = CEILING if piece.level > 0 else PATH_CEILING
	for crossing in crossings:
		var floor_height = piece.heights[crossing.station]
		# Cars fit below canopies and raised parts
		if building.bottom > floor_height+CLEARANCE*scale:
			continue
		var is_high = floor_height > HIGH*scale
		var low = floor_height-Elevation.DECK*scale if is_high else 0.0
		var high = min(floor_height+ceiling*scale, building.eave-0.1*scale)
		if high < low+MIN_HEIGHT*scale or low > building.eave or high < building.bottom:
			continue
		for j in range(strip.size()):
			if strip[j][0].distance_to(crossing.point) > 2.0*width+Elevation.STEP*scale and strip[j][2].distance_to(crossing.point) > 2.0*width+Elevation.STEP*scale:
				continue
			for ring in [ building.points ]+building.holes:
				for i in range(ring.size()):
					for line in Geometry2D.intersect_polyline_with_polygon(PackedVector2Array([ ring[i-1], ring[i] ]), strip[j]):
						building.openings.append({ from = line[0], to = line[-1], low = low, high = high })
	if building.openings.is_empty() or building.bottom > 0.1:
		return
	_line(network, building, piece, strip, min((ceiling-0.05)*scale, building.eave-0.15*scale), _areas_beside(piece, pieces, scale), scale)

# Hides the inside of the building behind walls along the road or track
static func _line(network, building, piece, strip: Array, top: float, beside: Array, scale: float):
	for j in range(strip.size()):
		if max(piece.heights[j], piece.heights[j+1]) > HIGH*scale:
			continue
		for side in [ [ strip[j][0], strip[j][3], strip[j][1]-strip[j][0] ], [ strip[j][1], strip[j][2], strip[j][0]-strip[j][1] ] ]:
			for inner in _inside(PackedVector2Array([ side[0], side[1] ]), building):
				for line in _outside(inner[0], inner[-1], beside):
					network.passage_walls.append({ from = line[0], to = line[-1], inward = side[2].normalized(), top = top, is_tunnel = false })
		for polygon in Geometry2D.intersect_polygons(strip[j], building.points):
			var covered = [ polygon ]
			for hole in building.holes:
				var rest = [ ]
				for part in covered:
					rest.append_array(Geometry2D.clip_polygons(part, hole))
				covered = rest
			for part in covered:
				network.passage_ceilings.append({ points = part, height = top, is_tunnel = false })

# Opens the buildings that tracks run through, and moves roofs above the tracks up. Those that are too low become taller
static func open_for_rails(network, rails: Array, buildings: Array, scale: float):
	var boxes = rails.map(func(rail): return _box(rail.positions).grow(RAIL_ROOM*scale))
	for building in buildings if !rails.is_empty() else [ ]:
		if building.get("is_open", false) or building.eave < 0.6*scale:
			continue
		var box = _box(building.points)
		for i in range(rails.size()):
			if !boxes[i].intersects(box):
				continue
			var rail = rails[i]
			var strip = _rail_strip(rail, scale)
			# Tracks can begin right at a wall, and the opening has to be wide enough for them as well
			var wide_strip = _rail_strip(rail, scale, RAIL_ROOM*scale)
			var inside = range(strip.size()).filter(func(j): return box.intersects(_box(strip[j])) and _overlap(strip[j], building.points) > 0.0)
			var total = 0.0
			var low = INF
			var high = -INF
			for j in inside:
				total += _overlap(strip[j], building.points)
				low = min(low, rail.heights[j], rail.heights[j+1])
				high = max(high, rail.heights[j], rail.heights[j+1])
			for hole in building.holes:
				for j in inside:
					total -= _overlap(strip[j], hole)
			var needed = high+RAIL_CEILING*scale
			if total < MIN_OVERLAP*scale*scale or building.bottom >= needed or building.eave < low+0.5*scale:
				continue
			if building.bottom > HIGH*scale:
				_move_up(building, scale, needed-building.bottom)
				building.erase("is_raised")
				continue
			if building.eave < needed+0.4*scale:
				_move_up(building, scale, needed+0.4*scale-building.eave)
				building.erase("is_raised")
			var openings = building.get("openings", [ ])
			for j in inside:
				var floor_height = min(rail.heights[j], rail.heights[j+1])
				for ring in [ building.points ]+building.holes:
					for k in range(ring.size()):
						for line in Geometry2D.intersect_polyline_with_polygon(PackedVector2Array([ ring[k-1], ring[k] ]), wide_strip[j]):
							openings.append({ from = line[0], to = line[-1], low = floor_height-Elevation.DECK*scale if floor_height > HIGH*scale else 0.0, high = max(rail.heights[j], rail.heights[j+1])+RAIL_CEILING*scale })
			building.openings = openings
			var beside = [ ]
			for n in range(rails.size()):
				if n != i and boxes[n].intersects(box):
					beside.append_array(_rail_strip(rails[n], scale).filter(func(quad): return box.intersects(_box(quad))))
			_line(network, building, rail, strip, needed-0.05*scale, beside, scale)
			for end in [ 0, -1 ]:
				var quad = strip[end]
				if max(rail.heights[end], 0.0) < HIGH*scale and Geometry2D.is_point_in_polygon(rail.positions[end], building.points) and !rails.any(func(other): return !is_same(other, rail) and min(other.positions[0].distance_to(rail.positions[end]), other.positions[-1].distance_to(rail.positions[end])) < 0.5):
					network.passage_walls.append({ from = quad[0 if end == 0 else 2], to = quad[1 if end == 0 else 3], inward = (rail.positions[1 if end == 0 else -2]-rail.positions[end]).normalized(), top = needed-0.05*scale, is_tunnel = false })

# Pass how far the first and the last area reach past the ends of the track
static func _rail_strip(rail, scale: float, extra: float = 0.0) -> Array:
	var result = [ ]
	for i in range(rail.positions.size()-1):
		var from = RAIL_ROOM*scale*rail.offsets[i]
		var to = RAIL_ROOM*scale*rail.offsets[i+1]
		result.append(PackedVector2Array([ rail.positions[i]-from, rail.positions[i]+from, rail.positions[i+1]+to, rail.positions[i+1]-to ]))
	if extra > 0.0 and !result.is_empty():
		var before = extra*(rail.positions[0]-rail.positions[1]).normalized()
		var after = extra*(rail.positions[-1]-rail.positions[-2]).normalized()
		result[0][0] += before
		result[0][1] += before
		result[-1][2] += after
		result[-1][3] += after
	return result

static func _inside(line: PackedVector2Array, building) -> Array:
	var lines = Geometry2D.intersect_polyline_with_polygon(line, building.points)
	for hole in building.holes:
		var rest = [ ]
		for part in lines:
			rest.append_array(Geometry2D.clip_polyline_with_polygon(part, hole))
		lines = rest
	return lines

# Splits a wall between two points into parts with what is open in each, and parts without an opening are solid
static func split_wall(from: Vector2, to: Vector2, openings: Array) -> Array:
	var length = from.distance_to(to)
	if length < 0.01:
		return [ ]
	var along = (to-from)/length
	var cuts = [ 0.0, length ]
	var here = [ ]
	for opening in openings:
		var a = opening.from-from
		var b = opening.to-from
		if max(abs(along.cross(a)), abs(along.cross(b))) > 0.05:
			continue
		var start = clamp(min(along.dot(a), along.dot(b)), 0.0, length)
		var end = clamp(max(along.dot(a), along.dot(b)), 0.0, length)
		if end-start > 0.02:
			here.append([ start, end, opening ])
			cuts.append_array([ start, end ])
	cuts.sort()
	var result = [ ]
	for i in range(cuts.size()-1):
		if cuts[i+1]-cuts[i] < 0.02:
			continue
		var middle = 0.5*(cuts[i]+cuts[i+1])
		var low = INF
		var high = -INF
		for opening in here:
			if middle > opening[0] and middle < opening[1]:
				low = min(low, opening[2].low)
				high = max(high, opening[2].high)
		result.append({ from = from+cuts[i]*along, to = from+cuts[i+1]*along, start = cuts[i]/length, end = cuts[i+1]/length, low = low, high = high })
	return result

# Returns the lower and upper rest of every part of a wall as its two ends, bottom and top
static func solid_walls(from: Vector2, to: Vector2, bottom: float, top: float, openings: Array) -> Array:
	var result = [ ]
	for part in split_wall(from, to, openings):
		if part.high < part.low:
			result.append([ part.from, part.to, bottom, top ])
			continue
		if part.low > bottom+0.05:
			result.append([ part.from, part.to, bottom, min(part.low, top) ])
		if part.high < top-0.05:
			result.append([ part.from, part.to, max(part.high, bottom), top ])
	return result
