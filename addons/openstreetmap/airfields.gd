extends RefCounted

# Finds runways, taxiways, aprons and helipads with their markings. airport_places.gd finds the places where aircraft park

const BuildingParts = preload("res://addons/openstreetmap/building_parts.gd")
const Geometry = preload("res://addons/openstreetmap/global/geometry.gd")
const Heights = preload("res://addons/openstreetmap/thirdparty/osm2world/heights.gd")
const Parking = preload("res://addons/openstreetmap/parking.gd")
const RoadNetwork = preload("res://addons/openstreetmap/road_network.gd")
const Skirts = preload("res://addons/openstreetmap/skirts.gd")

# Usual widths in meters for lines without one, and a higher order covers the others
const PAVED = { "runway": { width = 30.0, order = 2 }, "taxiway": { width = 15.0, order = 1 } }
const SOFT_SURFACES = [ "grass", "dirt", "earth", "ground", "sand", "snow", "ice", "water" ]
const PAD_RADIUS = 7.0
# Pads on ground that differs by more than this many meters become level discs with a slope around them
const PAD_STEP = 0.03
# Markings in meters
const DASH = 36.0
const DASH_GAP = 24.0
const STRIPE_LENGTH = 30.0
const STRIPE_WIDTH = 1.8
const LINE_WIDTH = 0.9
const NUMBER_HEIGHT = 9.0
const NUMBER_WIDTH = 4.0
# Strokes of the characters in runway numbers, from the lower left corner at 0, 0 to the upper right one at 1, 2
const STROKES = {
	"0": [ [ 0, 0, 1, 0 ], [ 1, 0, 1, 2 ], [ 1, 2, 0, 2 ], [ 0, 2, 0, 0 ] ],
	"1": [ [ 0.5, 0, 0.5, 2 ], [ 0.5, 2, 0.1, 1.6 ] ],
	"2": [ [ 0, 2, 1, 2 ], [ 1, 2, 1, 1 ], [ 1, 1, 0, 1 ], [ 0, 1, 0, 0 ], [ 0, 0, 1, 0 ] ],
	"3": [ [ 0, 2, 1, 2 ], [ 1, 2, 1, 0 ], [ 0.2, 1, 1, 1 ], [ 1, 0, 0, 0 ] ],
	"4": [ [ 0, 2, 0, 1 ], [ 0, 1, 1, 1 ], [ 1, 2, 1, 0 ] ],
	"5": [ [ 1, 2, 0, 2 ], [ 0, 2, 0, 1 ], [ 0, 1, 1, 1 ], [ 1, 1, 1, 0 ], [ 1, 0, 0, 0 ] ],
	"6": [ [ 1, 2, 0, 2 ], [ 0, 2, 0, 0 ], [ 0, 0, 1, 0 ], [ 1, 0, 1, 1 ], [ 1, 1, 0, 1 ] ],
	"7": [ [ 0, 2, 1, 2 ], [ 1, 2, 0.35, 0 ] ],
	"8": [ [ 0, 0, 1, 0 ], [ 1, 0, 1, 2 ], [ 1, 2, 0, 2 ], [ 0, 2, 0, 0 ], [ 0, 1, 1, 1 ] ],
	"9": [ [ 0, 0, 1, 0 ], [ 1, 0, 1, 2 ], [ 1, 2, 0, 2 ], [ 0, 2, 0, 1 ], [ 0, 1, 1, 1 ] ],
	"L": [ [ 0, 2, 0, 0 ], [ 0, 0, 1, 0 ] ],
	"C": [ [ 1, 2, 0, 2 ], [ 0, 2, 0, 0 ], [ 0, 0, 1, 0 ] ],
	"R": [ [ 0, 0, 0, 2 ], [ 0, 2, 1, 2 ], [ 1, 2, 1, 1 ], [ 1, 1, 0, 1 ], [ 0.4, 1, 1, 0 ] ],
}

# Returns lots for the road network, lines with their ends, width and color, pads, and a helicopter with its position, direction and id for every helipad
static func build(ways: Dictionary, relations: Array, nodes: Dictionary, node_tags: Dictionary, rect: Rect2, scale: float, buildings: Array, terrain = null) -> Dictionary:
	var result = { lots = [ ], field_lines = [ ], pads = [ ], vehicles = [ ] }
	for relation in relations:
		if relation.tags.get("aeroway", "") == "apron" and !_is_soft(relation.tags):
			var members = relation.members.filter(func(member): return ways.has(member.id))
			var holes = BuildingParts.assemble_rings(members.filter(func(member): return member.role == "inner").map(func(member): return ways[member.id].refs))
			for ring in BuildingParts.assemble_rings(members.filter(func(member): return member.role != "inner").map(func(member): return ways[member.id].refs)):
				Parking._add_lot(result.lots, [ ], ring, holes, relation.tags, nodes, rect, scale)
	var runways = ways.values().filter(func(way): return way.tags.get("aeroway", "") == "runway" and way.refs.size() > 1 and way.refs[0] != way.refs[-1])
	for way in ways.values():
		var kind = way.tags.get("aeroway", "")
		var is_closed = way.refs.size() > 3 and way.refs[0] == way.refs[-1]
		if is_closed and kind == "helipad":
			_add_helipad(result, center_of(way.refs.slice(1), nodes), "way/"+str(way.get("id", "")), way.tags, rect, scale, buildings, terrain)
		elif is_closed and kind == "apron" and !_is_soft(way.tags):
			Parking._add_lot(result.lots, [ ], way.refs, [ ], way.tags, nodes, rect, scale)
		elif !is_closed and PAVED.has(kind) and way.refs.size() > 1:
			_add_strip(result, way, kind, nodes, rect, scale, runways)
	for id in node_tags:
		if node_tags[id].get("aeroway", "") == "helipad":
			_add_helipad(result, nodes[id], "node/"+str(id), node_tags[id], rect, scale, buildings, terrain)
	return result

static func _is_soft(tags: Dictionary) -> bool:
	return tags.get("surface", "") in SOFT_SURFACES

static func center_of(refs: Array, nodes: Dictionary) -> Vector2:
	var sum = Vector2.ZERO
	for ref in refs:
		sum += nodes[ref]
	return sum/refs.size()

# Returns the width of a runway or taxiway in meters
static func width_of(tags: Dictionary) -> float:
	var mapped = Heights.parse_length(tags.get("width", ""))
	return mapped if mapped > 3.0 else PAVED[tags.aeroway].width

static func _add_strip(result: Dictionary, way: Dictionary, kind: String, nodes: Dictionary, rect: Rect2, scale: float, runways: Array):
	var line = PackedVector2Array()
	for ref in way.refs:
		if line.is_empty() or line[-1].distance_to(nodes[ref]) > 0.01:
			line.append(nodes[ref])
	if line.size() < 2:
		return
	var half = 0.5*scale*width_of(way.tags)
	var size = rect.size.x
	var known = { }
	for ref in way.refs:
		known[RoadNetwork._tile_of(nodes[ref], size)] = true
	var first = RoadNetwork._tile_of(nodes[way.refs[0]], size)
	# Every tile draws its own part, and the tile of the first node also covers tiles that don't know the way
	var owns = func(tile): return tile == Vector2i.ZERO or (first == Vector2i.ZERO and !known.has(tile))
	if !_is_soft(way.tags):
		var pieces = [ ]
		for polygon in Geometry2D.offset_polyline(line, half, Geometry2D.JOIN_ROUND if kind == "taxiway" else Geometry2D.JOIN_MITER, Geometry2D.END_BUTT):
			if Geometry2D.is_polygon_clockwise(polygon):
				continue
			var bounds = Rect2(polygon[0], Vector2.ZERO)
			for p in polygon:
				bounds = bounds.expand(p)
			var from = RoadNetwork._tile_of(bounds.position, size)
			var to = RoadNetwork._tile_of(bounds.end, size)
			for x in range(from.x, to.x+1):
				for y in range(from.y, to.y+1):
					if owns.call(Vector2i(x, y)):
						var corner = size*Vector2(x, y)
						var square = PackedVector2Array([ corner, corner+Vector2(size, 0), corner+Vector2(size, size), corner+Vector2(0, size) ])
						for part in Geometry2D.intersect_polygons(polygon, square):
							pieces.append_array(Geometry.polygon_pieces(part, [ ]))
		if !pieces.is_empty():
			result.lots.append({ pieces = pieces, surface = RoadNetwork.surface_of(way.tags, ""), order = PAVED[kind].order })
		_add_markings(result.field_lines, line, kind, half, size, scale, owns)
		if kind == "runway":
			_add_ends(result.field_lines, line, way, half, size, scale, owns, runways)

static func _add_markings(lines: Array, line: PackedVector2Array, kind: String, half: float, size: float, scale: float, owns: Callable):
	var add = func(from, to, width, is_yellow):
		if owns.call(RoadNetwork._tile_of(0.5*(from+to), size)):
			lines.append({ from = from, to = to, width = width*scale, is_yellow = is_yellow })
	var is_runway = kind == "runway"
	var passed = 0.0
	for i in range(line.size()-1):
		var length = line[i].distance_to(line[i+1])/scale
		var ahead = (line[i+1]-line[i]).normalized()
		var at = 0.0
		# Dashes go on across the bends of the line, and long lines get cut so that each tile has a share
		while at < length:
			var place = fposmod(passed+at, DASH+DASH_GAP)
			var end = min(length, at+(DASH if place < DASH else DASH+DASH_GAP)-place)
			end = max(end, at+0.1)
			var from = line[i]+scale*at*ahead
			var to = line[i]+scale*min(end, length)*ahead
			if place < DASH or !is_runway:
				add.call(from, to, LINE_WIDTH if is_runway else 0.3, !is_runway)
			if is_runway:
				for side in [ -1, 1 ]:
					var offset = side*(half-LINE_WIDTH*scale)*ahead.orthogonal()
					add.call(from+offset, to+offset, LINE_WIDTH, false)
			at = end
		passed += length

# Threshold stripes with the number behind them, seen from a landing aircraft
static func _add_ends(lines: Array, line: PackedVector2Array, way: Dictionary, half: float, size: float, scale: float, owns: Callable, runways: Array):
	var length = 0.0
	for i in range(line.size()-1):
		length += line[i].distance_to(line[i+1])/scale
	if length < 6*STRIPE_LENGTH:
		return
	var add = func(from, to, width):
		if owns.call(RoadNetwork._tile_of(0.5*(from+to), size)):
			lines.append({ from = from, to = to, width = width*scale, is_yellow = false })
	var stripes = int((half/scale-3.0)/(2*STRIPE_WIDTH))
	for end in [ [ line[0], line[1], way.refs[0] ], [ line[-1], line[-2], way.refs[-1] ] ]:
		# Mappers split runways into several ways
		if runways.any(func(other): return other.get("id", "") != way.get("id", "") and end[2] in [ other.refs[0], other.refs[-1] ]):
			continue
		var ahead = (end[1]-end[0]).normalized()
		var right = Vector2(-ahead.y, ahead.x)
		for i in range(1, stripes+1):
			for side in [ -1, 1 ]:
				var from = end[0]+6.0*scale*ahead+side*(2*i-0.5)*STRIPE_WIDTH*scale*right
				add.call(from, from+STRIPE_LENGTH*scale*ahead, STRIPE_WIDTH)
		var number = runway_number(way.tags.get("ref", ""), ahead)
		var digits = number.trim_suffix("L").trim_suffix("C").trim_suffix("R")
		var place = 12.0+STRIPE_LENGTH
		for text in [ number.substr(digits.length()), digits ]:
			for i in range(text.length()):
				var corner = end[0]+scale*(place*ahead+(i-0.5*(text.length()-1))*1.7*NUMBER_WIDTH*right-0.5*NUMBER_WIDTH*right)
				for stroke in STROKES.get(text[i], [ ]):
					var from = corner+scale*(stroke[0]*NUMBER_WIDTH*right+0.5*stroke[1]*NUMBER_HEIGHT*ahead)
					var to = corner+scale*(stroke[2]*NUMBER_WIDTH*right+0.5*stroke[3]*NUMBER_HEIGHT*ahead)
					var over = 0.5*LINE_WIDTH*scale*(to-from).normalized()
					add.call(from-over, to+over, LINE_WIDTH)
			if text != "":
				place += NUMBER_HEIGHT+5.0

# Returns the part of a tag such as 10L/28R that belongs to this direction, or nothing when neither fits
static func runway_number(ref: String, ahead: Vector2) -> String:
	var heading = rad_to_deg(atan2(ahead.x, -ahead.y))
	for part in ref.split("/"):
		var number = part.strip_edges().to_upper()
		# Numbers follow the magnetic compass, which can be off by a lot
		if number.to_int() > 0 and abs(wrapf(10.0*number.to_int()-heading, -180.0, 180.0)) < 60.0:
			return number
	return ""

# Pads lie on top of roads, taxiways and roofs. Level ones have their height above the sea and the triangles of their slope
static func _add_helipad(result: Dictionary, center: Vector2, id: String, tags: Dictionary, rect: Rect2, scale: float, buildings: Array, terrain):
	if !rect.has_point(center) or result.vehicles.any(func(other): return other.position.distance_to(center) < 2.0*PAD_RADIUS*scale):
		return
	result.vehicles.append({ kind = "helicopter", position = center, direction = Vector2.UP, id = "helicopter/"+id })
	var roof = -1.0
	for building in buildings:
		if Geometry2D.is_point_in_polygon(center, building.points):
			var height = BuildingParts.roof_height(building.roof_vertices, center)
			roof = max(roof, height+building.get("base", 0.0) if height > 0 else -1.0)
	var is_on_roof = roof > 0 or tags.get("location", "") in [ "roof", "rooftop" ]
	if is_on_roof and roof < 0 or !is_on_roof and _is_soft(tags):
		return
	var circle = PackedVector2Array(range(24).map(func(i): return center+scale*PAD_RADIUS*Vector2.from_angle(TAU*i/24)))
	var lines = [ ]
	for i in range(24):
		lines.append({ from = center.lerp(circle[i-1], 0.92), to = center.lerp(circle[i], 0.92), width = 0.3*scale, is_yellow = true })
	for stroke in [ [ -1.3, -2.0, -1.3, 2.0 ], [ 1.3, -2.0, 1.3, 2.0 ], [ -1.3, 0.0, 1.3, 0.0 ] ]:
		lines.append({ from = center+scale*Vector2(stroke[0], stroke[1]), to = center+scale*Vector2(stroke[2], stroke[3]), width = 0.6*scale, is_yellow = false })
	var pad = { circle = circle, lines = lines, surface = RoadNetwork.surface_of(tags, "footway"), roof = roof }
	if terrain != null and roof < 0:
		_level_pad(pad, center, scale, terrain)
	result.pads.append(pad)

static func _level_pad(pad: Dictionary, center: Vector2, scale: float, terrain):
	var heights = [ 0.0, 0.35, 0.7, 1.0 ].reduce(func(sum, share): return sum+Array(pad.circle).map(func(p): return terrain.ground_at(center.lerp(p, share))), [ ])
	if heights.max()-heights.min() < PAD_STEP*scale:
		return
	pad.level = heights.max()+PAD_STEP*scale
	var tops = PackedFloat32Array()
	tops.resize(pad.circle.size())
	tops.fill(pad.level)
	pad.skirt = Skirts.build(pad.circle, tops, terrain, scale, func(_p): return true)

# Returns triangles that aircraft stand on
static func collision_faces(pads: Array) -> PackedVector3Array:
	var faces = PackedVector3Array()
	for pad in pads:
		if pad.has("level"):
			for i in Geometry2D.triangulate_polygon(pad.circle):
				faces.append(Vector3(pad.circle[i].x, pad.level, pad.circle[i].y))
			faces.append_array(pad.skirt)
	return faces
