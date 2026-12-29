extends RefCounted

# Plans the trusses, arches, towers and cables of bridges from bridge:structure, and bridges.gd draws them

const Lanes = preload("res://addons/openstreetmap/thirdparty/osm2lanes/lanes.gd")
const Elevation = preload("res://addons/openstreetmap/elevation.gd")
const Network = preload("res://addons/openstreetmap/road_network.gd")
const Shores = preload("res://addons/openstreetmap/shores.gd")
const Heights = preload("res://addons/openstreetmap/thirdparty/osm2world/heights.gd")

# Other values look like a plain beam bridge
const TYPES = {
	"truss": "truss", "arch": "arch", "humpback": "arch", "suspension": "suspension", "simple-suspension": "suspension", "cable-stayed": "cable-stayed",
}
enum { STEEL, CABLE, CONCRETE }

# These are in meters
const MIN_LENGTH = 18.0
# Roads that are farther apart than this get their own structure
const GROUP_GAP = 4.0
# Roads this far above each other are the two decks of one bridge
const STACKED = 3.5
const EDGE = 0.7
# Trusses above the road fit bridges with up to this many lanes, and wider ones get theirs below the deck
const MAX_THROUGH_LANES = 4
const SPAN = 75.0
const PATH_SPAN = 45.0
const TRUSS_HEIGHT = 7.0
const PATH_TRUSS_HEIGHT = 3.4
const PANEL = 8.0
const PATH_PANEL = 4.0
const MIN_DEPTH = 1.6
const MAX_DEPTH = 6.0
# Shorter arches stay below the deck
const MIN_HIGH_ARCH = 120.0
const MAX_TOWER = 150.0
const LOWEST_TOWER = 5.0
# Mapped towers belong to a bridge when they stand this close to its edge, and their legs are closer together than this
const TOWER_DISTANCE = 12.0
const TOWER_SIZE = 25.0
const DECK = 0.8
# Sidewalks move this far out of the way of a road that is wider than mapped
const SHIFTED = 8.0
# Cables of a suspension bridge come this close to its deck in the middle
const LOW_CABLE = 1.6
# Lengths of the spans beside the towers, compared to the main one between them
const MIN_SIDE_SPAN = 0.1
const MAX_SIDE_SPAN = 0.6
# Cables run straight, and end where the road leaves their line by this much
const MAX_BEND = 3.0
# A bridge without towers has no cables of its own when it leads to a mapped tower at most this far ahead
const APPROACH = 1000.0
# Valleys count as deep when they reach this far below a bridge, compared to its length
const DEEP_VALLEY = 0.12

# Reads the towers that the map server lists around a tile, with positions in tile units
static func parse_towers(text: String, to_position: Callable) -> Array:
	var data = JSON.parse_string(text) if text != "" else null
	if !data is Array:
		return [ ]
	return data.map(func(tower):
		var tags = tower[2]
		return { position = to_position.call(tower[1], tower[0]), height = Heights.parse_length(tags.get("height", "")), is_drawn = tags.get("building", "no") != "no" or tags.get("building:part", "no") != "no", color = tags.get("building:colour", tags.get("colour", "")) })

# Returns the bridges around a tile, each with its chains of ways, the one that leads and its mapped towers
static func plan(ways: Dictionary, nodes: Dictionary, elevations: Dictionary, scale: float, drive_on_left: bool, towers: Array = [ ], terrain = null) -> Array:
	var types = _types_of(ways, nodes)
	if types.is_empty():
		return [ ]
	var lines = [ ]
	for id in ways:
		var way = ways[id]
		if elevations.has(id) and (Elevation.is_bridge(way.tags) or Elevation.is_rail_bridge(way.tags)) and way.refs.size() > 1:
			lines.append(_make_line(id, way, types.get(id, ""), nodes, elevations[id], scale, drive_on_left))
			lines[-1].terrain = terrain
	var chains = _make_chains(lines)
	# Roads lead, then the longest, and every tile has to pick the same one
	chains.sort_custom(func(a, b):
		if a.is_path != b.is_path:
			return b.is_path
		return a.length > b.length if abs(a.length-b.length) > 0.01 else a.id < b.id)
	var supports = [ ]
	for way in ways.values():
		if way.tags.has("bridge:support"):
			var points = Network._points(way.refs, nodes)
			supports.append(Network._box(points).get_center())
	towers = towers+_guess_towers(ways, nodes, towers, supports, scale)
	var bridges = [ ]
	var taken = { }
	for leader in chains:
		if leader.type == "" or leader.length < MIN_LENGTH*scale or taken.has(leader.id):
			continue
		taken[leader.id] = true
		var bridge = { type = leader.type, leader = leader, chains = [ leader ] }
		var is_growing = true
		while is_growing:
			is_growing = false
			for chain in chains:
				if !taken.has(chain.id) and (chain.type != "" or chain.is_path) and _belongs_to(chain, bridge, scale):
					taken[chain.id] = true
					bridge.chains.append(chain)
					is_growing = true
		bridge.towers = _find_towers(bridge, towers, scale) if bridge.type in [ "suspension", "cable-stayed" ] else [ ]
		bridge.supports = supports
		if bridge.type == "suspension" and bridge.towers.is_empty() and _is_approach(leader, towers, scale):
			bridge.type = "beam"
		bridges.append(bridge)
	return bridges

# Suspension bridges without mapped towers get two at the usual places along their outline, which is the same for all tiles. Its ends join the supports
static func _guess_towers(ways: Dictionary, nodes: Dictionary, towers: Array, supports: Array, scale: float) -> Array:
	var result = [ ]
	for way in ways.values():
		if way.tags.get("man_made", "") != "bridge" or TYPES.get(way.tags.get("bridge:structure", "")) != "suspension" or way.refs.size() < 4:
			continue
		var outline = Network._points(way.refs, nodes)
		var box = Network._box(outline).grow(TOWER_DISTANCE*scale)
		if towers.any(func(tower): return box.has_point(tower.position)):
			continue
		var ends = [ outline[0], outline[0] ]
		for a in outline:
			for b in outline:
				if a.distance_squared_to(b) > ends[0].distance_squared_to(ends[1]):
					ends = [ a, b ]
		var length = ends[0].distance_to(ends[1])
		if length < MIN_LENGTH*scale:
			continue
		var along = (ends[1]-ends[0]).normalized()
		var sides = Array(outline).map(func(p): return along.cross(p-ends[0]))
		var start = ends[0]+0.5*(sides.min()+sides.max())*Vector2(-along.y, along.x)
		supports.append_array([ start, start+length*along ])
		var share = _tower_share(length, scale)
		var main = (1.0-2.0*share)*length
		for t in [ share, 1.0-share ]:
			result.append({ position = start+t*length*along, height = -1.0, is_drawn = false, color = "", usual = { main = main, ahead = along if t < 0.5 else -along } })
	return result

static func _tower_share(length: float, scale: float) -> float:
	return 0.22 if length > 120.0*scale else 0.06

# Tells whether a chain leads to a mapped tower that stands beyond its end
static func _is_approach(chain, towers: Array, scale: float) -> bool:
	for end in [ [ chain.points[0], -_direction_at(chain, 0.0) ], [ chain.points[-1], _direction_at(chain, chain.length) ] ]:
		for tower in towers:
			var way = tower.position-end[0]
			var ahead = way.dot(end[1])
			if ahead > 0 and ahead < APPROACH*scale and abs(way.cross(end[1])) < 0.25*ahead+TOWER_SIZE*scale:
				return true
	return false

# Joins the legs and pieces of the mapped towers along a bridge
static func _find_towers(bridge, towers: Array, scale: float) -> Array:
	var length = bridge.leader.length
	var legs = [ ]
	for tower in towers:
		var s = _place_near(bridge.leader, tower.position)
		if bridge.type != "suspension" and (s < 0.02*length or s > 0.98*length):
			continue
		var station = _station(bridge, s)
		if abs((tower.position-station.point).cross(station.normal)) > 0.6*TOWER_SIZE*scale:
			continue
		var offset = (tower.position-station.point).dot(station.normal)
		if offset > station.outer_left-TOWER_DISTANCE*scale and offset < station.outer_right+TOWER_DISTANCE*scale:
			legs.append(tower.merged({ s = s }))
	legs.sort_custom(func(a, b): return a.s < b.s)
	var result = [ ]
	for leg in legs:
		if result.is_empty() or leg.s-result[-1].first > TOWER_SIZE*scale:
			result.append({ s = leg.s, first = leg.s, height = -1.0, is_drawn = false, color = "", usual = leg.get("usual") })
		var tower = result[-1]
		tower.s = 0.5*(tower.first+leg.s)
		tower.height = max(tower.height, leg.height)
		tower.is_drawn = tower.is_drawn or leg.is_drawn
		tower.color = leg.color if tower.color == "" else tower.color
	return result

# The outline of a bridge only names the type when none of its roads do
static func _types_of(ways, nodes) -> Dictionary:
	var types = { }
	for id in ways:
		var tags = ways[id].tags
		if tags.get("man_made", "") != "bridge" and TYPES.has(tags.get("bridge:structure", "")):
			types[id] = TYPES[tags["bridge:structure"]]
	for id in ways:
		var outline = ways[id]
		if outline.tags.get("man_made", "") != "bridge" or !TYPES.has(outline.tags.get("bridge:structure", "")) or outline.refs.size() < 4:
			continue
		var polygon = Network._points(outline.refs, nodes)
		var box = Network._box(polygon)
		var inside = [ ]
		for other in ways:
			var way = ways[other]
			if (Elevation.is_bridge(way.tags) or Elevation.is_rail_bridge(way.tags)) and way.refs.size() > 1:
				var points = Network._points(way.refs, nodes)
				var distances = Network._distances(points)
				if [ 0.2, 0.5, 0.8 ].all(func(t):
						var point = _point_on(points, distances, t*distances[-1])
						return box.has_point(point) and Geometry2D.is_point_in_polygon(point, polygon)):
					inside.append(other)
		if !inside.any(func(other): return types.has(other)):
			for other in inside:
				types[other] = TYPES[outline.tags["bridge:structure"]]
	return types

static func _make_line(id, way, type, nodes, profile, scale, drive_on_left) -> Dictionary:
	var tags = way.tags
	var points = Network._points(way.refs, nodes)
	var is_rail = !tags.has("highway")
	var line = { id = str(id), type = type, refs = way.refs, points = points, distances = Network._distances(points), profile = profile, scale = scale, is_path = is_rail or tags.highway in Network.PATHS, lanes = 0, left = -1.9*scale, right = 1.9*scale, is_lift = tags.get("bridge:movable", "") == "lift", color = tags.get("bridge:colour", tags.get("bridge:color", "")) }
	if !is_rail:
		var lanes = Lanes.parse(tags, drive_on_left)
		if line.is_path and lanes.size() == 1 and tags.get("width", "").is_valid_float():
			lanes[0].width = clamp(float(tags.width), 0.5, 12.0)
		var bounds = Network.lane_bounds(lanes, tags, scale, drive_on_left)
		line.left = bounds[0]
		line.right = bounds[-1]
		line.lanes = lanes.filter(func(lane): return lane.type in [ Lanes.DRIVING, Lanes.BUS, Lanes.SHARED_LEFT_TURN ]).size()
	return line

# Joins ways of the same kind that follow each other
static func _make_chains(lines) -> Array:
	var ends = { }
	for line in lines:
		for ref in [ line.refs[0], line.refs[-1] ]:
			if !ends.has(ref):
				ends[ref] = [ ]
			ends[ref].append(line)
	var used = { }
	var chains = [ ]
	for line in lines:
		if used.has(line.id):
			continue
		used[line.id] = true
		var parts = [ [ line, false ] ]
		for at_end in [ true, false ]:
			while true:
				var last = parts[-1 if at_end else 0]
				var ref = last[0].refs[-1 if at_end != last[1] else 0]
				var next = null
				var best = 0.8
				for other in ends[ref]:
					if used.has(other.id) or other.type != line.type or other.is_path != line.is_path:
						continue
					var is_reversed = (other.refs[0] == ref) != at_end
					var ahead = _outward(last[0], ref).dot(-_outward(other, ref))
					if ahead > best:
						best = ahead
						next = [ other, is_reversed ]
				if next == null:
					break
				used[next[0].id] = true
				if at_end:
					parts.append(next)
				else:
					parts.push_front(next)
		chains.append(_make_chain(parts))
	return chains

# Returns the direction from a way towards the end that it has at a node
static func _outward(line, ref) -> Vector2:
	return (line.points[0]-line.points[1]).normalized() if line.refs[0] == ref else (line.points[-1]-line.points[-2]).normalized()

# Neighboring tiles walk along a chain in the same direction
static func _make_chain(parts) -> Dictionary:
	var first = parts[0][0].points[-1 if parts[0][1] else 0]
	var last = parts[-1][0].points[0 if parts[-1][1] else -1]
	if first.x > last.x or (first.x == last.x and first.y > last.y):
		parts.reverse()
		parts = parts.map(func(part): return [ part[0], !part[1] ])
	var chain = { parts = [ ], points = PackedVector2Array(), distances = PackedFloat32Array(), type = parts[0][0].type, is_path = parts[0][0].is_path, id = parts[0][0].id, color = "", length = 0.0 }
	for part in parts:
		var line = part[0]
		chain.parts.append({ line = line, is_reversed = part[1], from = chain.length, to = chain.length+line.distances[-1] })
		var count = line.points.size()
		for i in range(count):
			var j = count-1-i if part[1] else i
			if i > 0 or chain.points.is_empty():
				chain.points.append(line.points[j])
				chain.distances.append(chain.length+(line.distances[-1]-line.distances[j] if part[1] else line.distances[j]))
		chain.length += line.distances[-1]
		if line.id < chain.id:
			chain.id = line.id
		if line.color != "":
			chain.color = line.color
	return chain

static func _point_on(points, distances, s) -> Vector2:
	var i = clampi(distances.bsearch(s)-1, 0, distances.size()-2)
	return points[i].lerp(points[i+1], clamp(inverse_lerp(distances[i], distances[i+1], s), 0.0, 1.0))

static func _direction_at(chain, s) -> Vector2:
	return (_point_on(chain.points, chain.distances, min(s+3.0, chain.length))-_point_on(chain.points, chain.distances, max(s-3.0, 0.0))).normalized()

# Returns the edges and the height of a chain beside a point, or null where it doesn't reach
static func _beside(chain, point, normal):
	var nearest = INF
	var place = 0.0
	for i in range(chain.points.size()-1):
		var closest = Geometry2D.get_closest_point_to_segment(point, chain.points[i], chain.points[i+1])
		if closest.distance_squared_to(point) < nearest:
			nearest = closest.distance_squared_to(point)
			place = chain.distances[i]+closest.distance_to(chain.points[i])
	var offset = (_point_on(chain.points, chain.distances, place)-point).dot(normal)
	if nearest-offset*offset > 4.0:
		return null
	for part in chain.parts:
		if place <= part.to+0.01:
			var line = part.line
			var s = part.to-place if part.is_reversed else place-part.from
			var is_flipped = (_direction_at(chain, place).dot(Vector2(normal.y, -normal.x)) < 0) != part.is_reversed
			return { left = offset-line.right if is_flipped else offset+line.left, right = offset-line.left if is_flipped else offset+line.right, height = line.scale*Elevation.height_at(line.profile, s)+line.scale*Elevation.height_at(line.profile, s, "grounds"), lanes = line.lanes, is_path = chain.is_path }
	return null

static func _belongs_to(chain, bridge, scale) -> bool:
	# A tile may only know a part of one of them, and the shorter one tells
	if chain.is_path and chain.length > bridge.leader.length:
		return bridge.chains.any(func(other): return _runs_along(other, { chains = [ chain ] }, scale))
	return _runs_along(chain, bridge, scale)

static func _runs_along(chain, bridge, scale) -> bool:
	var votes = 0
	for t in [ 0.1, 0.3, 0.5, 0.7, 0.9 ]:
		var s = t*chain.length
		var point = _point_on(chain.points, chain.distances, s)
		var direction = _direction_at(chain, s)
		var normal = Network._normal(direction)
		var own = _beside(chain, point, normal)
		for other in bridge.chains:
			var beside = _beside(other, point, normal)
			if own != null and beside != null and beside.left < own.right+GROUP_GAP*scale and beside.right > own.left-GROUP_GAP*scale and abs(_direction_at(other, _place_near(other, point)).dot(direction)) > 0.9:
				votes += 1
				break
	return votes >= 3

static func _place_near(chain, point) -> float:
	var nearest = INF
	var place = 0.0
	for i in range(chain.points.size()-1):
		var closest = Geometry2D.get_closest_point_to_segment(point, chain.points[i], chain.points[i+1])
		if closest.distance_squared_to(point) < nearest:
			nearest = closest.distance_squared_to(point)
			place = chain.distances[i]+closest.distance_to(chain.points[i])
	return place

# Returns the middle, edges and lowest and highest deck of a bridge at a distance along it
static func _station(bridge, s) -> Dictionary:
	s = clamp(s, 0.0, bridge.leader.length)
	var point = _point_on(bridge.leader.points, bridge.leader.distances, s)
	var normal = Network._normal(_direction_at(bridge.leader, s))
	var station = { s = s, point = point, normal = normal, left = INF, right = -INF, outer_left = INF, outer_right = -INF, low = INF, high = -INF, lanes = 0, decks = [ ] }
	for chain in bridge.chains:
		var beside = _beside(chain, point, normal)
		if beside == null:
			continue
		station.outer_left = min(station.outer_left, beside.left)
		station.outer_right = max(station.outer_right, beside.right)
		if beside.is_path and !bridge.leader.is_path:
			continue
		station.left = min(station.left, beside.left)
		station.right = max(station.right, beside.right)
		station.low = min(station.low, beside.height)
		station.high = max(station.high, beside.height)
		station.lanes += beside.lanes
		station.decks.append(beside)
	return station

# Decks beside each other can differ in height too, but only stacked ones cover each other
static func _is_stacked(station, scale) -> bool:
	return station.decks.any(func(a): return station.decks.any(func(b): return a.height-b.height > STACKED*scale and min(a.right, b.right)-max(a.left, b.left) > 0.5*(b.right-b.left)))

# Lists stations that share their edges, which keeps a span straight even where the lanes change
static func _span(bridge, from, to, count) -> Array:
	var stations = range(count+1).map(func(i): return _station(bridge, lerpf(from, to, float(i)/count)))
	for keys in [ [ "left", "right" ], [ "outer_left", "outer_right" ] ]:
		var left = stations.map(func(station): return station[keys[0]]).min()
		var right = stations.map(func(station): return station[keys[1]]).max()
		for station in stations:
			station[keys[0]] = left
			station[keys[1]] = right
	return stations

# Collects the beams, panels and piers of one tile
class Builder:
	var rect
	var scale
	var is_open
	var blocks_road
	# Beams and panels have true elevations, and piers count from the ground
	var terrain = null
	var beams = [ ]
	var panels = [ ]
	var piers = [ ]
	# Ranges along a bridge that need no other piers, as strips
	var spans = [ ]
	var color = ""
	var cable_color = ""

	func ground_at(p: Vector2) -> float:
		return terrain.smooth_at(p) if terrain != null else 0.0

	func has(station) -> bool:
		return rect.has_point(station.point)

	func add(from: Vector3, to: Vector3, size: float, side: Vector2, kind = STEEL, is_solid = false):
		beams.append({ from = from, to = to, size = size*scale, side = Vector3(side.x, 0, side.y), kind = kind, color = { STEEL: color, CABLE: cable_color }.get(kind, ""), is_solid = is_solid })

	func keep_open(stations, margin = 1.0):
		var outline = PackedVector2Array()
		for i in range(stations.size()):
			outline.append(stations[i].point+(stations[i].outer_left-margin*scale)*stations[i].normal)
		for i in range(stations.size()-1, -1, -1):
			outline.append(stations[i].point+(stations[i].outer_right+margin*scale)*stations[i].normal)
		spans.append(outline)

	func add_pier(station, from, to):
		var position = station.point+0.5*(station.left+station.right)*station.normal
		var pier = { position = position, direction = Vector2(station.normal.y, -station.normal.x), height = station.low-DECK*scale-ground_at(position), width = 0.8*(to-from) }
		if rect.has_point(position) and pier.height > Network.WALL_HEIGHT*scale and !blocks_road.call(pier):
			piers.append(pier)

# Returns a point of the structure, where side is 0 for the left and 1 for the right
static func _at(station, side: int, height: float, edge: float, is_outer = false) -> Vector3:
	var offset = (station["outer_left" if is_outer else "left"]-edge) if side == 0 else (station["outer_right" if is_outer else "right"]+edge)
	var place = station.point+offset*station.normal
	return Vector3(place.x, height, place.y)

# Tells with is_open whether the space between four corners is clear of lower roads down to a height, and with blocks_road whether a pier stands in one
static func build(bridges: Array, rect: Rect2, scale: float, is_open: Callable, blocks_road: Callable, terrain = null) -> Builder:
	var builder = Builder.new()
	builder.rect = rect
	builder.scale = scale
	builder.is_open = is_open
	builder.blocks_road = blocks_road
	builder.terrain = terrain
	for bridge in bridges:
		if !Network._box(bridge.leader.points).grow(60.0*scale).intersects(rect):
			continue
		builder.color = bridge.leader.color
		# Suspension bridges paint their cables like their towers
		builder.cable_color = bridge.towers[0].color if bridge.type == "suspension" and !bridge.towers.is_empty() else ""
		match bridge.type:
			"truss": _add_trusses(builder, bridge)
			"arch": _add_arches(builder, bridge)
			"suspension": _add_suspension(builder, bridge)
			"cable-stayed": _add_stays(builder, bridge)
	return builder

# Every span of a truss bridge starts and ends on a pier, and a part that moves up is always a span of its own
static func _add_trusses(builder, bridge):
	var scale = builder.scale
	var limits = [ 0.0 ]
	var lifts = [ ]
	for part in bridge.leader.parts:
		if part.line.is_lift:
			if !lifts.is_empty() and lifts[-1][1] == part.from:
				lifts[-1][1] = part.to
			else:
				lifts.append([ part.from, part.to ])
	for lift in lifts:
		for limit in lift:
			if limit > limits[-1]+1.0:
				limits.append(limit)
	if bridge.leader.length > limits[-1]+1.0:
		limits.append(bridge.leader.length)
	for i in range(limits.size()-1):
		var length = limits[i+1]-limits[i]
		if length < 0.6*MIN_LENGTH*scale:
			continue
		var count = max(1, roundi(length/((PATH_SPAN if bridge.leader.is_path else SPAN)*scale)))
		for j in range(count):
			_add_truss(builder, bridge, limits[i]+length*j/count, limits[i]+length*(j+1)/count)
	for lift in lifts:
		for end in [ [ lift[0], -1.0 ], [ lift[1], 1.0 ] ]:
			_add_lift_tower(builder, bridge, end[0], end[1], lift[1]-lift[0])

static func _add_truss(builder, bridge, from, to):
	var scale = builder.scale
	var is_path = bridge.leader.is_path
	var count = max(4, 2*roundi(0.5*(to-from)/((PATH_PANEL if is_path else PANEL)*scale)))
	var stations = _span(bridge, from, to, count)
	if !Rect2(builder.rect).grow(60.0*scale).intersects(Rect2(stations[0].point, Vector2.ZERO).expand(stations[-1].point).grow(1.0)):
		return
	var middle = stations[count/2]
	var is_stacked = _is_stacked(middle, scale)
	var is_below = !is_stacked and stations.map(func(station): return station.lanes).max() > MAX_THROUGH_LANES
	builder.keep_open(stations)
	builder.add_pier(stations[0], stations[0].left, stations[0].right)
	if to > bridge.leader.length-1.0:
		builder.add_pier(stations[-1], stations[0].left, stations[0].right)
	if is_stacked:
		_add_web(builder, stations, func(station, _t): return station.low-0.4*scale, func(station, _t): return station.high-0.4*scale if station.high-station.low > STACKED*scale else null, EDGE*scale, 0.55)
	elif is_below:
		_add_web(builder, stations, func(station, t): return max(station.low-DECK*scale-lerpf(MAX_DEPTH, 0.6*MAX_DEPTH, sin(PI*t))*scale, builder.ground_at(station.point)+1.2*scale) if station.low-DECK*scale-builder.ground_at(station.point) > (MIN_DEPTH+1.2)*scale else null, func(station, _t): return station.low-DECK*scale, -scale, 0.45, true)
	else:
		_add_through_truss(builder, stations, is_path)

# Draws two flat trusses between a lower and an upper edge, which leave out the places without a height
static func _add_web(builder, stations, bottom, top, edge, size, needs_room = false):
	var count = stations.size()-1
	for i in range(count):
		var a = stations[i]
		var b = stations[i+1]
		if !builder.rect.has_point(0.5*(a.point+b.point)):
			continue
		var heights = [ bottom.call(a, float(i)/count), bottom.call(b, float(i+1)/count), top.call(a, float(i)/count), top.call(b, float(i+1)/count) ]
		if heights.has(null):
			continue
		if needs_room and !builder.is_open.call([ a, b ], min(heights[0], heights[1])-builder.ground_at(0.5*(a.point+b.point))):
			continue
		for side in range(2):
			var corners = [ _at(a, side, heights[0], edge), _at(b, side, heights[1], edge), _at(a, side, heights[2], edge), _at(b, side, heights[3], edge) ]
			builder.add(corners[0], corners[1], size, a.normal)
			builder.add(corners[2], corners[3], size, a.normal)
			builder.add(corners[0], corners[2], 0.7*size, a.normal)
			if i == count-1:
				builder.add(corners[1], corners[3], 0.7*size, a.normal)
			var is_rising = i%2 == 0
			builder.add(corners[0 if is_rising else 2], corners[3 if is_rising else 1], 0.7*size, a.normal)
		if needs_room:
			builder.add(_at(a, 0, heights[0], edge), _at(a, 1, heights[0], edge), 0.6*size, a.normal)

static func _add_through_truss(builder, stations, is_path):
	var scale = builder.scale
	var count = stations.size()-1
	var length = stations[-1].s-stations[0].s
	var base = (PATH_TRUSS_HEIGHT if is_path else TRUSS_HEIGHT)*scale
	var extra = clamp(0.12*length-0.5*base, 0.0, 0.6*base)
	var size = 0.28 if is_path else 0.5
	var edge = (0.45 if is_path else EDGE)*scale
	# The upper edge bends a little at every panel, and the ends slope down to the deck
	var top = func(i): return stations[i].high+(0.0 if i == 0 or i == count else base+extra*sin(PI*(i-1)/(count-2.0)))
	for i in range(count):
		var a = stations[i]
		var b = stations[i+1]
		if !builder.rect.has_point(0.5*(a.point+b.point)):
			continue
		for side in range(2):
			builder.add(_at(a, side, top.call(i), edge), _at(b, side, top.call(i+1), edge), size, a.normal)
			builder.add(_at(a, side, a.high-0.3*scale, edge), _at(b, side, b.high-0.3*scale, edge), size, a.normal)
			if i > 0:
				builder.add(_at(a, side, a.high, edge), _at(a, side, top.call(i), edge), 0.7*size, a.normal)
			if i > 0 and i < count-1:
				# Diagonals fall towards the middle
				if 2*i < count:
					builder.add(_at(a, side, top.call(i), edge), _at(b, side, b.high, edge), 0.6*size, a.normal)
				else:
					builder.add(_at(a, side, a.high, edge), _at(b, side, top.call(i+1), edge), 0.6*size, a.normal)
		if i > 0:
			builder.add(_at(a, 0, top.call(i), edge), _at(a, 1, top.call(i), edge), 0.7*size, a.normal)
			if i == 1 or i == count-1:
				builder.add(_at(a, 0, top.call(i)-0.16*base, edge), _at(a, 1, top.call(i)-0.16*base, edge), 0.7*size, a.normal)
			if i < count-1:
				for side in range(2):
					builder.add(_at(a, side, top.call(i), edge), _at(b, 1-side, top.call(i+1), edge), 0.35*size, a.normal)

# Towers hold the weights that balance a span that moves up
static func _add_lift_tower(builder, bridge, s, outward, length):
	var scale = builder.scale
	var depth = 5.0*scale
	var stations = [ _station(bridge, s), _station(bridge, s+outward*depth) ]
	stations = [ stations[0], stations[1] if abs(stations[1].s-s) > 1.0 else _station(bridge, s-outward*depth) ]
	if !builder.has(stations[0]):
		return
	stations[1].left = stations[0].left
	stations[1].right = stations[0].right
	var top = stations[0].high+clamp(0.55*length, 14.0*scale, 60.0*scale)
	var edge = 1.5*scale
	var levels = max(3, roundi((top-stations[0].high)/(8.0*scale)))
	for station in stations:
		for side in range(2):
			_add_leg(builder, station, side, top, edge, 0.9)
		for i in range(1, levels+1):
			var height = lerpf(stations[0].high, top, float(i)/levels)
			builder.add(_at(station, 0, height, edge), _at(station, 1, height, edge), 0.6, station.normal)
	for side in range(2):
		for i in range(levels):
			var heights = [ lerpf(stations[0].high, top, float(i)/levels), lerpf(stations[0].high, top, float(i+1)/levels) ]
			builder.add(_at(stations[0], side, heights[1], edge), _at(stations[1], side, heights[1], edge), 0.5, stations[0].normal)
			builder.add(_at(stations[i%2], side, heights[0], edge), _at(stations[1-i%2], side, heights[1], edge), 0.4, stations[0].normal)
	var weight = 0.5*(_at(stations[0], 0, top, 0.0)+_at(stations[1], 0, top, 0.0))
	var other = 0.5*(_at(stations[0], 1, top, 0.0)+_at(stations[1], 1, top, 0.0))
	builder.add(weight+Vector3(0, -3.0*scale, 0), other+Vector3(0, -3.0*scale, 0), 3.2, stations[0].normal, CONCRETE)

# Legs reach the ground unless a road is in the way
static func _add_leg(builder, station, side, top, edge, size, kind = STEEL, is_outer = false):
	var foot = _at(station, side, 0.0, edge, is_outer)
	var ground = builder.ground_at(Vector2(foot.x, foot.z))
	var pier = { position = Vector2(foot.x, foot.z), direction = Vector2(station.normal.y, -station.normal.x), height = max(station.low-ground, builder.scale), width = size*builder.scale }
	var is_blocked = builder.blocks_road.call(pier)
	foot.y = max(ground, station.low-DECK*builder.scale) if is_blocked else ground-Shores.DEPTH*builder.scale
	builder.add(foot, Vector3(foot.x, top, foot.z), size, station.normal, kind, !is_blocked)

# Long arches rise above the deck, and short ones carry it from below
static func _add_arches(builder, bridge):
	var scale = builder.scale
	var length = bridge.leader.length
	var middle = _station(bridge, 0.5*length)
	var height = middle.low-DECK*scale-builder.ground_at(middle.point)
	# Arches across a deep valley stand below the deck
	if length < MIN_HIGH_ARCH*scale or bridge.leader.is_path or builder.terrain != null and height > DEEP_VALLEY*length:
		if height > 2.2*scale:
			var number = max(1, roundi(length/clamp(6.0*height, 14.0*scale, 60.0*scale)))
			for i in range(number):
				_add_low_arch(builder, bridge, length*i/number, length*(i+1)/number)
		return
	var span = (0.5 if length > 300.0*scale else 0.8)*length
	var from = 0.5*(length-span)
	var count = max(10, 2*roundi(0.5*span/(11.0*scale)))
	var stations = range(count+1).map(func(i): return _station(bridge, from+span*i/count))
	builder.keep_open(stations)
	for station in [ stations[0], stations[-1] ]:
		builder.add_pier(station, station.left, station.right)
	var size = clamp(span/(130.0*scale), 0.9, 2.6)
	var edge = (0.4+0.5*size)*scale
	var rise = 0.17*span
	var dip = min(0.75*max(height, 0.0), 0.3*rise)
	# The deck changes its height along the arch, but the arch itself has a clean curve
	var feet = [ stations[0].low-DECK*scale-dip, stations[-1].low-DECK*scale-dip ]
	var rib = func(i): return lerpf(feet[0], feet[1], float(i)/count)+(rise+dip)*(1.0-pow(2.0*i/count-1.0, 2))
	for i in range(count+1):
		var a = stations[i]
		var b = stations[min(i+1, count)]
		if i < count and builder.rect.has_point(0.5*(a.point+b.point)):
			for side in range(2):
				builder.add(_at(a, side, rib.call(i), edge), _at(b, side, rib.call(i+1), edge), size, a.normal)
		if !builder.has(a) or i == 0 or i == count:
			continue
		var clear = rib.call(i)-a.high
		if clear > 1.5*scale:
			for side in range(2):
				builder.add(_at(a, side, rib.call(i), edge), _at(a, side, a.low-0.4*scale, edge), 0.25, a.normal)
		if clear > 8.0*scale and i%2 == 0:
			builder.add(_at(a, 0, rib.call(i), edge), _at(a, 1, rib.call(i), edge), 0.5*size, a.normal)

static func _add_low_arch(builder, bridge, from, to):
	var scale = builder.scale
	var foot = min(1.2*scale, 0.08*(to-from))
	var count = 12
	var stations = _span(bridge, from+foot, to-foot, count)
	if !range(count).all(func(i): return builder.is_open.call([ stations[i], stations[i+1] ], 0.0)):
		return
	builder.keep_open([ _station(bridge, from) ]+stations+[ _station(bridge, to) ])
	builder.add_pier(_station(bridge, from), stations[0].left, stations[0].right)
	if to > bridge.leader.length-1.0:
		builder.add_pier(_station(bridge, to), stations[0].left, stations[0].right)
	for i in range(count):
		var a = stations[i]
		var b = stations[i+1]
		if !builder.rect.has_point(0.5*(a.point+b.point)):
			continue
		var heights = [ ]
		for j in [ 0, 1 ]:
			var ground = builder.ground_at(stations[i+j].point)
			var under = stations[i+j].low-DECK*scale-ground
			heights.append(ground+max(0.0, (under-0.5*scale)*sqrt(max(0.0, 1.0-pow(2.0*(i+j)/count-1.0, 2)))))
		var edge = 0.2*scale
		for side in range(2):
			var outside = (1 if side == 1 else -1)*a.normal
			builder.panels.append({ points = [ _at(a, side, heights[0], edge), _at(b, side, heights[1], edge), _at(b, side, b.low-0.5*DECK*scale, edge), _at(a, side, a.low-0.5*DECK*scale, edge) ], normal = Vector3(outside.x, 0, outside.y) })
		var slope = Vector3(b.point.x-a.point.x, heights[1]-heights[0], b.point.y-a.point.y)
		var across = Vector3(a.normal.x, 0, a.normal.y)
		var down = slope.cross(across).normalized()
		builder.panels.append({ points = [ _at(a, 0, heights[0], edge), _at(b, 0, heights[1], edge), _at(b, 1, heights[1], edge), _at(a, 1, heights[0], edge) ], normal = down if down.y < 0 else -down })

# Returns the towers along a bridge with the height of their top. Mapped ones win, and those without a height get a usual one, which rise tells above the deck
static func _place_towers(bridge, scale, usual: Array, steepness) -> Array:
	var length = bridge.leader.length
	var towers = bridge.towers if !bridge.towers.is_empty() else usual.map(func(share): return { s = share*length, height = -1.0, is_drawn = false })
	var gap = towers[0].usual.main if towers[0].get("usual") != null else 2.0*min(towers[0].s, length-towers[-1].s)
	for i in range(towers.size()-1):
		if towers[0].get("usual") == null:
			gap = min(gap, towers[i+1].s-towers[i].s) if i > 0 else towers[1].s-towers[0].s
	var result = [ ]
	for tower in towers:
		var station = _station(bridge, tower.s)
		var ground = bridge.leader.parts[0].line.terrain.natural_at(station.point) if bridge.leader.parts[0].line.terrain != null else 0.0
		var has_height = ground+tower.height*scale > station.high+LOWEST_TOWER*scale
		var top = ground+tower.height*scale if has_height else station.high+clamp(steepness*gap, LOWEST_TOWER*scale, MAX_TOWER*scale)
		result.append({ s = tower.s, station = station, top = top, rise = -1.0 if has_height else top-station.high, is_drawn = tower.is_drawn and has_height })
	return result

static func _add_tower(builder, station, height, size, kind) -> float:
	var scale = builder.scale
	var top = station.high+height
	if builder.has(station):
		for side in range(2):
			_add_leg(builder, station, side, top, (0.5+0.5*size)*scale, size, kind, true)
		for t in [ 1.0, 0.6 ] if height > 12.0*scale else [ 1.0 ]:
			var beam = station.high+t*height-0.5*size*scale
			builder.add(_at(station, 0, beam, 0.0, true), _at(station, 1, beam, 0.0, true), 0.8*size, station.normal, kind)
	return top

# Tiles only see a part of a long bridge, and cables stay in one piece when they depend on the towers, the deck right below them and the supports nearby
static func _add_suspension(builder, bridge):
	var scale = builder.scale
	var length = bridge.leader.length
	var share = _tower_share(length, scale)
	var towers = _place_towers(bridge, scale, [ share, 1.0-share ], 0.11)
	var usual = bridge.towers[0].usual if !bridge.towers.is_empty() else null
	var main = usual.main if usual != null else 0.0
	for i in range(towers.size()-1):
		main = max(main, towers[i+1].s-towers[i].s)
	if main == 0.0:
		main = 0.56*length
	var size = clamp(main/(140.0*scale), 0.5, 4.0)
	var spacing = clamp(main/(10.0*scale), 3.0, 10.0)*scale
	for tower in towers:
		if !tower.is_drawn:
			_add_tower(builder, tower.station, tower.top-tower.station.high, size, STEEL)
	# The second tower counts even when the road to it isn't known here
	var beyond = 0
	if usual != null and towers.size() == 1:
		beyond = 1 if usual.ahead.dot(_direction_at(bridge.leader, towers[0].s)) > 0 else -1
		var other = towers[0].merged({ s = towers[0].s+beyond*main }, true)
		towers = towers+[ other ] if beyond > 0 else [ other ]+towers
	var limits = [ 0.0, length ] if bridge.towers.is_empty() else [ _side_end(bridge, towers, main, -1, scale) if beyond >= 0 else towers[0].s, _side_end(bridge, towers, main, 1, scale) if beyond <= 0 else towers[-1].s ]
	var count = max(12, roundi((limits[1]-limits[0])/spacing))
	builder.keep_open(range(count+1).map(func(i): return _station(bridge, lerpf(limits[0], limits[1], float(i)/count))), SHIFTED)
	var edge = (0.5+0.5*size)*scale
	var ends = [ { s = limits[0], top = null } ]+towers+[ { s = limits[1], top = null } ]
	for i in range(ends.size()-1):
		var from = ends[i]
		var to = ends[i+1]
		if to.s-from.s < scale:
			continue
		# Heights count from the deck, which carries the cable in the middle of the bridge and at both ends
		var top_of = func(tower, station): return tower.top if tower.rise < 0 else station.high+tower.rise
		var cable = func(station):
			var t = inverse_lerp(from.s, to.s, station.s)
			if from.top != null and to.top != null:
				var low = station.high+LOW_CABLE*scale
				return low+(lerpf(top_of.call(from, station), top_of.call(to, station), t)-low)*pow(2.0*t-1.0, 2)
			var u = t if to.top == null else 1.0-t
			return station.high+(top_of.call(from if to.top == null else to, station)-station.high)*(1.0-u)*(1.0-0.48*u)
		var steps = max(2, roundi((to.s-from.s)/spacing))
		for j in range(steps):
			var a = _station(bridge, lerpf(from.s, to.s, float(j)/steps))
			var b = _station(bridge, lerpf(from.s, to.s, float(j+1)/steps))
			if a.s == b.s or !builder.rect.has_point(0.5*(a.point+b.point)):
				continue
			for side in range(2):
				builder.add(_at(a, side, cable.call(a), edge, true), _at(b, side, cable.call(b), edge, true), clamp(0.3*size, 0.15, 0.9), a.normal, CABLE)
				if cable.call(b) > b.high+0.5*scale and j < steps-1:
					builder.add(_at(b, side, cable.call(b), edge, true), _at(b, side, b.high-0.3*scale, edge, true), 0.1, b.normal, CABLE)

# Returns where the cable beyond the first or last tower ends, which is at a mapped support, where the road bends away, or at the end of the bridge
static func _side_end(bridge, towers: Array, main: float, direction: int, scale: float) -> float:
	var tower = towers[0 if direction < 0 else -1]
	var end = 0.0 if direction < 0 else bridge.leader.length
	var reach = min(abs(end-tower.s), MAX_SIDE_SPAN*main)
	for support in bridge.supports:
		var s = _place_near(bridge.leader, support)
		var distance = (s-tower.s)*direction
		var station = _station(bridge, s)
		var offset = (support-station.point).dot(station.normal)
		if distance > MIN_SIDE_SPAN*main and distance < reach and support.distance_to(station.point+offset*station.normal) < 2.0*scale and offset > station.outer_left-TOWER_DISTANCE*scale and offset < station.outer_right+TOWER_DISTANCE*scale:
			reach = distance
	if towers.size() > 1:
		var next = towers[1 if direction < 0 else -2]
		var ahead = (tower.station.point-next.station.point).normalized()
		var distance = MIN_SIDE_SPAN*main
		while distance < reach:
			var point = _point_on(bridge.leader.points, bridge.leader.distances, tower.s+direction*distance)
			if abs(ahead.cross(point-tower.station.point)) > MAX_BEND*scale:
				reach = distance
			distance += 5.0*scale
	return tower.s+direction*reach

static func _add_stays(builder, bridge):
	var scale = builder.scale
	var length = bridge.leader.length
	var is_short = length < 110.0*scale
	var towers = _place_towers(bridge, scale, [ 0.5 ] if is_short else [ 0.25, 0.75 ], 0.3 if is_short else 0.2)
	var size = clamp(length/(220.0*scale), 0.6, 3.0)
	builder.keep_open(range(41).map(func(i): return _station(bridge, length*i/40.0)))
	for i in range(towers.size()):
		var tower = towers[i].station
		var top = towers[i].top
		if !towers[i].is_drawn:
			_add_tower(builder, tower, top-tower.high, size, CONCRETE)
		# Stays reach the end of the bridge or halfway to the next tower
		var before = towers[i].s if i == 0 else 0.5*(towers[i].s-towers[i-1].s)
		var after = length-towers[i].s if i == towers.size()-1 else 0.5*(towers[i+1].s-towers[i].s)
		var reach = 0.96*min(before, after)
		var count = clampi(roundi(reach/(10.0*scale)), 3, 14)
		for j in range(1, count+1):
			for direction in [ -1.0, 1.0 ]:
				var foot = _station(bridge, towers[i].s+direction*reach*j/count)
				if !builder.rect.has_point(0.5*(foot.point+tower.point)):
					continue
				for side in range(2):
					builder.add(_at(tower, side, top-0.35*(top-tower.high)*(1.0-float(j)/count), (0.5+0.5*size)*scale, true), _at(foot, side, foot.high-0.3*scale, 0.4*scale, true), 0.18, tower.normal, CABLE)
