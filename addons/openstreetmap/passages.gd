extends RefCounted

# Makes room for roads and tracks that run through tunnels and buildings. Buildings with tracks or the paths of a station inside get is_hall, and stay open without walls beside the way. These tunnels are tubes on the ground with the buildings on top, and cuttings.gd handles those below it

const Elevation = preload("res://addons/openstreetmap/elevation.gd")
const Kinds = preload("res://addons/openstreetmap/building_kinds.gd")

# These are in meters, and the roof of a tunnel stays below the decks of the streets that cross it
const ROOF = Elevation.CLEARANCE-0.05
const CLEARANCE = 2.4
const CEILING = Elevation.CLEARANCE-0.25
const PATH_CEILING = Elevation.PATH_CLEARANCE
const EDGE = 0.3
# Has to match the levels in road_network.gd
const ROAD = 2
const PATH = 0
const THICKNESS = 0.4
# Lower buildings keep their walls, and roads that run this high pass over the ground floor
const MIN_HEIGHT = 2.3
const HIGH = 1.0
# Trains need this much room above the rails and on each side of the middle of the track
const RAIL_CEILING = 5.1
const RAIL_ROOM = 1.95
# Halls that reach less far than this above raised tracks stay below them
const HALL_ROOM = 2.2
const CANOPY_REACH = 3.0
# Ceilings of halls hang this far below the roof
const CEILING_GAP = 0.35
const SHOULDERS = 0.5
# In square units
const SLIVER = 0.02
# Openings with this lower end also cut the foundation, because floors lie above the ground on a slope
const GROUND = -1000.0
const PASSAGES = [ "building_passage", "covered" ]
# Overlaps smaller than this many square meters come from inaccurate maps
const MIN_OVERLAP = 3.0

static func is_passage(tags: Dictionary) -> bool:
	return tags.get("tunnel", "no") in PASSAGES or !(tags.get("covered", "no") in [ "no", "" ])

# Adds walls and ceilings to the network, cuts openings into the buildings and returns the footprints of all tunnels. Pass a function that returns how high a piece lies above the ground at a station and an offset to its right
static func build(network: Dictionary, pieces: Array, junctions: Dictionary, nodes: Dictionary, buildings: Array, scale: float, floor_at: Callable, terrain = null) -> Array:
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
		_cut_buildings(network, pieces, tubes, buildings, scale, terrain)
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

# Lists the areas of all other roads and paths near a piece that run at the ground, and no wall belongs in them
static func _areas_beside(piece, pieces: Array, scale: float) -> Array:
	var box = _box(piece.positions).grow(20.0*scale)
	var result = [ ]
	for other in pieces:
		if is_same(other, piece) or !box.intersects(_box(other.positions).grow(10.0*scale)):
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

# Returns how far the ground at a place lies above the floor of a building. Heights of roads and tracks count from the ground, and those of buildings from their floor
static func _rise(p: Vector2, building, terrain) -> float:
	return terrain.ground_at(p)-building.get("base", 0.0) if terrain != null else 0.0

# Returns how far a corner of a road or track lies above the floor of a building
static func _level_of(piece, i: int, building, terrain) -> float:
	return Elevation.RoadNetwork.height_above_sea(piece, i, terrain)-(building.get("base", 0.0) if terrain != null else 0.0)

# Opens the walls wherever a road enters or leaves a building
static func _cut_buildings(network, pieces: Array, tubes: Array, buildings: Array, scale: float, terrain):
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
							building.openings.append({ from = line[0], to = line[-1], low = GROUND, high = ROOF*scale })
		var near = range(pieces.size()).filter(func(i): return !pieces[i].is_tunnel and boxes[i].intersects(box))
		_make_room(building, near.map(func(i): return pieces[i]), scale, terrain)
		for i in near:
			_cut_building(network, building, pieces[i], pieces, scale, terrain)

# Halls and roofs count from the middle of a slope and may lie too low above the paths of a station
static func _make_room(building, pieces: Array, scale: float, terrain):
	var needed = 0.0
	var lower_side = building.bottom if building.bottom > 0.1 else building.eave-0.3*scale
	for piece in pieces:
		if !piece.is_in_hall or piece.is_raised:
			continue
		for i in range(piece.positions.size()-1):
			for p in [ piece.positions[i], 0.5*(piece.positions[i]+piece.positions[i+1]), piece.positions[i+1] ]:
				var missing = _rise(p, building, terrain)+PATH_CEILING*scale-lower_side
				if missing > needed and missing < PATH_CEILING*scale and Geometry2D.is_point_in_polygon(p, building.points):
					needed = missing
	if needed > 0.0:
		_move_up(building, scale, needed)
		building.erase("is_raised")

static func _cut_building(network, building, piece, pieces: Array, scale: float, terrain):
	var crossings = [ ]
	# Paths often change right at a wall, and reaching past their ends opens it for both of them
	var line = PackedVector2Array(piece.positions)
	if piece.is_passage:
		line[0] += scale*(line[0]-line[1]).normalized()
		line[-1] += scale*(line[-1]-line[-2]).normalized()
	for ring in [ building.points ]+building.holes:
		for i in range(ring.size()):
			for j in range(piece.positions.size()-1):
				var point = Geometry2D.segment_intersects_segment(ring[i-1], ring[i], line[j], line[j+1])
				if point != null:
					crossings.append({ point = point, station = j })
	if crossings.is_empty():
		if piece.is_passage and building.bottom <= 0.1 and Geometry2D.is_point_in_polygon(piece.positions[0], building.points):
			_line(network, building, piece, _strip(piece, 0.0), (PATH_CEILING-0.05)*scale, _areas_beside(piece, pieces, scale), scale, terrain, building.eave-0.15*scale)
		return
	# Driveways that end in a garage stop at its wall, and so do paths that end at a door
	var is_inside = [ 0, -1 ].any(func(end): return Geometry2D.is_point_in_polygon(piece.points[end], building.points) and !_goes_on(piece, end, pieces))
	if is_inside and !piece.is_passage and piece.level != ROAD:
		return
	var strip = _strip(piece, 0.0)
	var wide_strip = _reach_out(strip, scale) if piece.is_passage else strip
	var width = piece.base_bounds[-1]-piece.base_bounds[0]
	var ceiling = CEILING if piece.level > 0 else PATH_CEILING
	for crossing in crossings:
		var rise = _rise(crossing.point, building, terrain)
		var floor_height = _level_of(piece, crossing.station, building, terrain) if piece.is_raised else piece.heights[crossing.station]+rise
		# Cars fit below canopies and raised parts
		if building.bottom > 0.1 and building.bottom > floor_height+CLEARANCE*scale:
			continue
		var is_high = piece.heights[crossing.station] > HIGH*scale
		var low = floor_height-Elevation.DECK*scale if is_high else GROUND
		var high = min(floor_height+ceiling*scale, building.eave-0.1*scale)
		if high < max(low, floor_height)+MIN_HEIGHT*scale or low > building.eave or (building.bottom > 0.1 and high < building.bottom):
			continue
		for j in range(strip.size()):
			if Geometry2D.get_closest_point_to_segment(crossing.point, piece.positions[j], piece.positions[j+1]).distance_to(crossing.point) > 2.0*width+Elevation.STEP*scale:
				continue
			for ring in [ building.points ]+building.holes:
				for i in range(ring.size()):
					for part in Geometry2D.intersect_polyline_with_polygon(PackedVector2Array([ ring[i-1], ring[i] ]), wide_strip[j]):
						building.openings.append({ from = part[0], to = part[-1], low = low, high = high })
						building.is_hall = building.get("is_hall", false) or piece.is_in_hall
	if building.openings.is_empty() or building.bottom > 0.1:
		return
	_line(network, building, piece, strip, (ceiling-0.05)*scale, _areas_beside(piece, pieces, scale), scale, terrain, building.eave-0.15*scale)

# Tells whether another path begins or passes where this one ends
static func _goes_on(piece, end: int, pieces: Array) -> bool:
	return piece.level == PATH and pieces.any(func(other): return other.level == PATH and !is_same(other, piece) and other.refs.has(piece.refs[end]))

# Hides the inside of the building behind walls along the road or track. Pass how high they reach above the ground and at most above the floor of the building
static func _line(network, building, piece, strip: Array, height: float, beside: Array, scale: float, terrain, highest: float = INF):
	# Station halls stay open inside
	if piece.get("is_in_hall", false):
		return
	for j in range(strip.size()):
		if max(piece.heights[j], piece.heights[j+1]) > HIGH*scale:
			continue
		var top = min(height, highest-_rise(piece.positions[j], building, terrain))
		for side in [ [ strip[j][0], strip[j][3], strip[j][1]-strip[j][0] ], [ strip[j][1], strip[j][2], strip[j][0]-strip[j][1] ] ]:
			for inner in _inside(PackedVector2Array([ side[0], side[1] ]), building):
				for line in _outside(inner[0], inner[-1], beside):
					network.passage_walls.append({ from = line[0], to = line[-1], inward = side[2].normalized(), top = top, is_tunnel = false, owner = building })
		for polygon in Geometry2D.intersect_polygons(strip[j], building.points):
			var covered = [ polygon ]
			for hole in building.holes:
				var rest = [ ]
				for part in covered:
					rest.append_array(Geometry2D.clip_polygons(part, hole))
				covered = rest
			for part in covered:
				network.passage_ceilings.append({ points = part, height = top, is_tunnel = false, owner = building })

# Call this last, because roofs move for tracks and tunnels
static func open_roofs(pieces: Array, buildings: Array, scale: float, terrain = null):
	for piece in pieces:
		if !piece.get("is_in_hall", false) or !piece.is_raised:
			continue
		var box = _box(piece.positions).grow(4.0*scale)
		for building in buildings:
			if !building.get("is_open", false) and box.intersects(_box(building.points)):
				_open_roof(building, piece, scale, terrain)

# Cuts the roof above stairs that come out of it
static func _open_roof(building, piece, scale: float, terrain):
	# People are wider than the points that they walk along
	var strip = _reach_out(_strip(piece, SHOULDERS*scale), SHOULDERS*scale)
	var box = _box(building.points)
	for j in range(strip.size()):
		if !box.intersects(_box(strip[j])) or _overlap(strip[j], building.points) <= 0.0:
			continue
		var levels = [ j, j+1 ].map(func(i): return _level_of(piece, i, building, terrain))
		var low = levels.min()-Elevation.DECK*scale
		var high = levels.max()+MIN_HEIGHT*scale
		var quad = strip[j] if !Geometry2D.is_polygon_clockwise(strip[j]) else PackedVector2Array([ strip[j][3], strip[j][2], strip[j][1], strip[j][0] ])
		var vertices = PackedVector3Array()
		var normals = PackedVector3Array()
		for i in range(0, building.roof_vertices.size(), 3):
			var corners = [ 0, 1, 2 ].map(func(k): return building.roof_vertices[i+k])
			var normal = building.roof_normals[i]
			var flat = PackedVector2Array(corners.map(func(corner): return Vector2(corner.x, corner.z)))
			if _area(flat) < SLIVER:
				continue
			if corners.map(func(corner): return corner.y).max() < low or corners.map(func(corner): return corner.y).min() > high or !_box(flat).intersects(_box(quad)):
				for k in range(3):
					vertices.append(corners[k])
					normals.append(building.roof_normals[i+k])
				continue
			var plane = Plane(corners[0], corners[1], corners[2])
			var rest = flat
			for k in range(4):
				var along = (quad[k]-quad[k-1]).normalized()
				var parts = [ _half(rest, quad[k], along, -1.0), _half(rest, quad[k], along, 1.0) ]
				rest = parts[1]
				for n in range(1, parts[0].size()-1):
					# People would bump into thin rests
					if abs((parts[0][n]-parts[0][0]).cross(parts[0][n+1]-parts[0][0])) < 2.0*SLIVER:
						continue
					for p in [ parts[0][0], parts[0][n], parts[0][n+1] ]:
						vertices.append(Vector3(p.x, (plane.d-plane.normal.x*p.x-plane.normal.z*p.y)/plane.normal.y, p.y))
						normals.append(normal)
		building.roof_vertices = vertices
		building.roof_normals = normals

# Returns the part of a convex polygon on one side of a line, in the same order
static func _half(polygon: PackedVector2Array, p: Vector2, along: Vector2, side: float) -> PackedVector2Array:
	var result = PackedVector2Array()
	for i in range(polygon.size()):
		var from = polygon[i-1]
		var to = polygon[i]
		var a = side*along.cross(from-p)
		var b = side*along.cross(to-p)
		if (a > 0.0) != (b > 0.0):
			result.append(from.lerp(to, a/(a-b)))
		if b > 0.0:
			result.append(to)
	return result

# Opens the buildings that tracks run through, and moves roofs above the tracks up. Those that are too low become taller, and halls below the tracks end at the deck
static func open_for_rails(network, rails: Array, buildings: Array, scale: float, terrain = null):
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
			var lowest = INF
			var levels = { }
			for j in inside:
				total += _overlap(strip[j], building.points)
				for k in [ j, j+1 ]:
					levels[k] = _level_of(rail, k, building, terrain)
					low = min(low, levels[k])
					high = max(high, levels[k])
					lowest = min(lowest, rail.heights[k])
			for hole in building.holes:
				for j in inside:
					total -= _overlap(strip[j], hole)
			var needed = high+RAIL_CEILING*scale
			# Canopies that end right below the tracks belong above them
			var is_canopy = building.bottom > HIGH*scale and lowest > HIGH*scale and Array(building.roof_vertices).any(func(p): return p.y > low-CANOPY_REACH*scale)
			if total < MIN_OVERLAP*scale*scale or building.bottom >= needed or (building.eave < low+0.5*scale and !is_canopy):
				continue
			var below = low-(Elevation.DECK+0.1)*scale
			if building.bottom <= 0.1 and lowest > HIGH*scale and building.eave < low+HALL_ROOM*scale and below > MIN_HEIGHT*scale:
				_move_up(building, scale, min(0.0, below-building.eave))
				building.erase("is_raised")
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
				var floor_height = min(levels[j], levels[j+1])
				for ring in [ building.points ]+building.holes:
					for k in range(ring.size()):
						for line in Geometry2D.intersect_polyline_with_polygon(PackedVector2Array([ ring[k-1], ring[k] ]), wide_strip[j]):
							openings.append({ from = line[0], to = line[-1], low = floor_height-Elevation.DECK*scale if min(rail.heights[j], rail.heights[j+1]) > HIGH*scale else GROUND, high = max(levels[j], levels[j+1])+RAIL_CEILING*scale })
			building.openings = openings
			building.is_hall = true
			building.ceiling = max(building.get("ceiling", 0.0), needed+0.2*scale)
	for list in [ "passage_walls", "passage_ceilings" ]:
		network[list] = network[list].filter(func(part): return !part.has("owner") or !part.owner.get("is_hall", false))
		for part in network[list]:
			part.erase("owner")

# Pass how far the first and the last area reach past the ends of the track
static func _rail_strip(rail, scale: float, extra: float = 0.0) -> Array:
	var result = [ ]
	for i in range(rail.positions.size()-1):
		var from = RAIL_ROOM*scale*rail.offsets[i]
		var to = RAIL_ROOM*scale*rail.offsets[i+1]
		result.append(PackedVector2Array([ rail.positions[i]-from, rail.positions[i]+from, rail.positions[i+1]+to, rail.positions[i+1]-to ]))
	return _reach_out(result, extra) if extra > 0.0 else result

# Makes the first and the last area of a strip longer
static func _reach_out(strip: Array, extra: float) -> Array:
	var result = strip.map(func(quad): return quad.duplicate())
	if !result.is_empty():
		for ends in [ [ 0, 0, 3 ], [ 0, 1, 2 ], [ -1, 2, 1 ], [ -1, 3, 0 ] ]:
			result[ends[0]][ends[1]] += extra*(strip[ends[0]][ends[1]]-strip[ends[0]][ends[2]]).normalized()
	return result

static func _inside(line: PackedVector2Array, building) -> Array:
	var lines = Geometry2D.intersect_polyline_with_polygon(line, building.points)
	for hole in building.holes:
		var rest = [ ]
		for part in lines:
			rest.append_array(Geometry2D.clip_polyline_with_polygon(part, hole))
		lines = rest
	return lines

# Returns the underside of a canopy or the ceiling of a hall as triangles that face down, with the same openings as the roof. Empty for other buildings
static func ceiling_faces(building: Dictionary, scale: float) -> PackedVector3Array:
	var faces = PackedVector3Array()
	var is_canopy = building.bottom > 0.1
	if !is_canopy and !building.get("is_hall", false):
		return faces
	# Halls below offices end at the height that their trains need
	var limit = INF if building.kind == Kinds.STATION else building.get("ceiling", INF)
	for i in range(0, building.roof_vertices.size(), 3):
		if abs(building.roof_normals[i].y) < 0.05:
			continue
		var corners = [ ]
		for j in [ 0, 2, 1 ]:
			var p = building.roof_vertices[i+j]
			corners.append(Vector3(p.x, building.bottom if is_canopy else min(max(p.y, building.eave)-CEILING_GAP*scale, limit), p.z))
		faces.append_array(corners)
	return faces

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
