extends RefCounted

# Works out how high roads run on bridges and how deep in tunnels, with the ramps that lead there, in meters above the ground
# Mapped layers only tell which road is on top, and a smooth ride matters more than the exact height

const Heights = preload("res://addons/openstreetmap/thirdparty/osm2world/heights.gd")
const Lanes = preload("res://addons/openstreetmap/thirdparty/osm2lanes/lanes.gd")
const RoadNetwork = preload("res://addons/openstreetmap/road_network.gd")
const Areas = preload("res://addons/openstreetmap/areas.gd")
const Platforms = preload("res://addons/openstreetmap/platforms.gd")
const Stations = preload("res://addons/openstreetmap/stations.gd")
const Cuttings = preload("res://addons/openstreetmap/cuttings.gd")

# These are in meters, and clearance is the free space below a bridge
const CLEARANCE = 5.0
const PATH_CLEARANCE = 3.0
# Creeks need little room, and more of it makes the short bridges above them steeper
const CREEK_CLEARANCE = 0.4
const DECK = 0.8
# Bridges that cross nothing on the map, such as rivers, aim for this height
const BASE_HEIGHT = 5.5
# Ramps for cars and for people, before smoothing makes them gentler at both ends
const SLOPE = 0.06
const PATH_SLOPE = 0.08
# Heights are sampled this often along a road
const STEP = 6.0
const PATH_STEP = 4.0
# Raise this for gentler crests and dips, and bridges also get longer ramps
const SMOOTH_LENGTH = 20.0
const PATH_SMOOTH_LENGTH = 5.0
# Bridges stay up between two high points that are closer than this
const DIP_LENGTH = 170.0
# Intersections stay level this far beyond their edges
const LEVEL_MARGIN = 1.5
# How much side streets hold a ramp down, from 0 to 1
const SIDE_WEIGHT = 0.03
# Lower parts of a ramp keep their slope and reach the ground
const HIGH = 2.0
# Slopes fade into the ground below this height, and what's lower than the second one stays flat
const FOOT = 0.8
const FLAT = 0.15
# How far a bridge may change the height of the roads around it
const APPROACH = 450.0
# Bridges above bridges need several rounds to settle
const PASSES = 5
# Longer road tunnels stay hidden, because streets above them would raise half a city. Neighboring tiles only agree below the size of a tile
const MAX_TUNNEL = 420.0
# Bridges count as stacked when the middle of one lies this far inside the other
const MIN_STACKED = 1.0
# Decks that overlap by less than this may touch
const EDGE = 0.5
# Roads that come down to a tunnel may be this steep
const TUNNEL_SLOPE = 0.1
# Ramps may be this steep after a crosswalk
const CROSSWALK_SLOPE = 0.075
# Stands in place of a depth for tunnels that only have raised tracks above them, and nothing has to climb over these
const BELOW_TRACKS = -1.0
# Large roads run through a hill or below a lid and stay on the ground, and all other streets dip below it
const LEVEL_TUNNELS = [ "motorway", "trunk" ]
# Tunnels keep their straight line where it runs above the ground by up to this much
const MAX_RISE = 1.0
# Large roads need this much of a hill above them to go through it
const HILL = 3.0
# Long tunnels and those that end at a bridge need a hill of this height to go below it
const HIGH_HILL = 15.0
const DIP_SLOPE = 0.09
const DIP_SMOOTH_LENGTH = 10.0
# Paths belong to the road on a bridge when the gap between their edges is smaller than this for some length, in meters
const COMPANION_GAP = 6.0
const MIN_COMPANION = 20.0
# No road is wider than this from its middle to a path beside it
const MAX_COMPANION = 30.0
# Tracks beside each other on the same layer share their height, also with a platform between them
const TRACK_GAP = 20.0
# Platforms without a layer only level tracks that are this close
const PLATFORM_REACH = 6.0
# Tracks with a larger difference than this in meters along the platforms of a station really climb
const MAX_STATION_RISE = 8.0
const STATION_SLOPE = 0.025
# Steepest slopes of long trains on viaducts, and on the ramps that lead there
const HEAVY_RAILWAYS = [ "rail", "subway", "narrow_gauge", "monorail" ]
const HEAVY_SLOPE = 0.03
const EMBANKMENT_SLOPE = 0.045
# Platforms that are closer to each other than this belong to the same station
const STATION_GAP = 25.0
# Tracks on this layer and below it stay hidden like tunnels, because only gaps between tunnels lie that deep
const DEEP_LAYER = -2
# Units from a station to where all corners of a tile count again
const OWNER_FADE = 110.0
# Floors of a station follow the closest track within this distance
const FLOOR_REACH = 60.0
# Stairs climb this much faster than paths
const STAIRS = 10.0

# The tile itself, and then its neighbors in the order of the maps
const CELLS = [ Vector2i(0, 0), Vector2i(-1, -1), Vector2i(0, -1), Vector2i(1, -1), Vector2i(-1, 0), Vector2i(1, 0), Vector2i(-1, 1), Vector2i(0, 1), Vector2i(1, 1) ]
const CORNERS = [ Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1) ]

const RAILWAYS = [ "rail", "light_rail", "tram", "narrow_gauge", "subway", "monorail" ]

static func is_bridge(tags: Dictionary) -> bool:
	return tags.get("highway", "") != "" and !(tags.highway in RoadNetwork.HIDDEN) and !(tags.get("bridge", "no") in [ "no", "" ]) and tags.get("tunnel", "no") != "yes" and tags.get("indoor", "no") != "yes" and tags.get("area", "no") != "yes"

static func is_rail_bridge(tags: Dictionary) -> bool:
	return tags.get("railway", "") in RAILWAYS and !tags.has("highway") and !(tags.get("bridge", "no") in [ "no", "" ]) and tags.get("tunnel", "no") != "yes"

static func is_road_tunnel(tags: Dictionary) -> bool:
	return tags.get("highway", "") != "" and !(tags.highway in RoadNetwork.HIDDEN+RoadNetwork.PATHS+[ "service" ]) and tags.get("tunnel", "no") == "yes" and tags.get("indoor", "no") != "yes" and tags.get("area", "no") != "yes"

# Returns how deep every road tunnel runs that is short enough to draw, by way id, and zero for those on the ground that other roads have to climb over
static func short_tunnels(ways: Dictionary, nodes: Dictionary, scale: float, terrain = null) -> Dictionary:
	var garages = _underground_parking(ways, nodes)
	var waiting = ways.values().filter(func(way): return way.refs.size() > 1 and (is_road_tunnel(way.tags) or _leads_underground(way, garages, nodes)))
	var result = { }
	# Streets that go from a tunnel straight onto a bridge have no room for a ramp
	var bridge_ends = { }
	for way in ways.values():
		if is_bridge(way.tags) and !_is_path(way) and way.refs.size() > 1:
			bridge_ends[way.refs[0]] = true
			bridge_ends[way.refs[-1]] = true
	while !waiting.is_empty():
		var chain = [ waiting.pop_back() ]
		var next = 0
		while next < chain.size():
			var refs = chain[next].refs
			next += 1
			for way in waiting.filter(func(other): return other.refs.any(func(ref): return refs.has(ref))):
				waiting.erase(way)
				chain.append(way)
		var box = chain.reduce(func(sum, way): return sum.merge(_box(way, nodes)), _box(chain[0], nodes))
		var hill = chain.map(func(way): return _hill_above(way, nodes, terrain, scale)).max()
		# Maps from the server have all parts of a long tunnel, and only those below a hill have a floor that fits
		if box.size.length() < MAX_TUNNEL*scale or (hill > HIGH_HILL and chain.all(func(way): return way.tags.get("tunnel:complete", "") == "yes")):
			var is_large = chain.any(func(way): return way.tags.highway.trim_suffix("_link") in LEVEL_TUNNELS)
			var is_level = is_large and hill <= HILL
			# Every tile has to choose the same depth, but only those at the end of a long tunnel know about a bridge there
			var depth = 0.0 if is_level or hill <= HIGH_HILL and chain.any(func(way): return way.refs.any(func(ref): return bridge_ends.has(ref))) else _depth_of(chain)
			if hill <= HILL and _is_below_tracks(chain, box, ways, nodes):
				depth = BELOW_TRACKS
			for way in chain:
				result[way.id] = depth
	return result

# Tells whether only raised tracks pass above a tunnel. Such streets stay on the ground, whatever their layer says
static func _is_below_tracks(chain: Array, box: Rect2, ways: Dictionary, nodes: Dictionary) -> bool:
	var result = false
	for way in ways.values():
		var is_track = way.tags.get("railway", "") in RAILWAYS
		if way.refs.size() < 2 or chain.has(way) or !(is_track or way.tags.has("highway") and !(way.tags.highway in RoadNetwork.HIDDEN)) or way.tags.get("indoor", "no") != "no":
			continue
		if !(way.tags.get("tunnel", "no") in [ "no", "" ]) or !_box(way, nodes).intersects(box, true) or !chain.any(func(tunnel): return _crosses(tunnel, way, nodes)):
			continue
		if _layer(way.tags) < 1:
			return false
		result = result or is_track
	return result

# Ways that share a node there only meet
static func _crosses(way: Dictionary, other: Dictionary, nodes: Dictionary) -> bool:
	for i in range(1, way.refs.size()):
		for j in range(1, other.refs.size()):
			if other.refs[j] in [ way.refs[i-1], way.refs[i] ] or other.refs[j-1] in [ way.refs[i-1], way.refs[i] ]:
				continue
			if Geometry2D.segment_intersects_segment(nodes[way.refs[i-1]], nodes[way.refs[i]], nodes[other.refs[j-1]], nodes[other.refs[j]]) != null:
				return true
	return false

static func _underground_parking(ways: Dictionary, nodes: Dictionary) -> Array:
	return ways.values().filter(func(way): return way.tags.get("amenity", "") == "parking" and way.tags.get("parking", "") == "underground" and way.refs.size() > 3 and way.refs[0] == way.refs[-1]).map(func(way): return PackedVector2Array(way.refs.map(func(ref): return nodes[ref])))

# Service tunnels often belong to private garages that nobody mapped, and only those into a mapped one get drawn
static func _leads_underground(way: Dictionary, garages: Array, nodes: Dictionary) -> bool:
	return !garages.is_empty() and way.tags.get("highway", "") == "service" and way.tags.get("tunnel", "no") == "yes" and garages.any(func(outline): return way.refs.any(func(ref): return Geometry2D.is_point_in_polygon(nodes[ref], outline)))

# Returns how far a hill reaches above a straight line between the ends of a way, in meters
static func _hill_above(way: Dictionary, nodes: Dictionary, terrain, scale: float) -> float:
	if terrain == null:
		return 0.0
	var length = 0.0
	for i in range(1, way.refs.size()):
		length += nodes[way.refs[i-1]].distance_to(nodes[way.refs[i]])
	var from = terrain.natural_at(nodes[way.refs[0]])
	var to = terrain.natural_at(nodes[way.refs[-1]])
	var result = 0.0
	var before = 0.0
	for i in range(1, way.refs.size()):
		var a = nodes[way.refs[i-1]]
		var b = nodes[way.refs[i]]
		var count = ceili(a.distance_to(b)/(STEP*scale))
		for j in range(count):
			var t = float(j)/count
			result = max(result, terrain.natural_at(a.lerp(b, t))-lerpf(from, to, (before+t*a.distance_to(b))/length))
		before += a.distance_to(b)
	return result/scale

# Tunnels only have a single depth below their ends, which fits their highest vehicles
static func _depth_of(chain: Array) -> float:
	var clearance = 0.0
	for way in chain:
		clearance = max(clearance, _mapped_clearance(way.tags))
	return (clearance if clearance > 0 else CLEARANCE)+Cuttings.SLAB

# Returns zero for roads without a height limit
static func _mapped_clearance(tags) -> float:
	var result = 0.0
	for key in [ "maxheight", "maxheight:physical" ]:
		var mapped = Heights.parse_length(tags.get(key, ""))
		if mapped > 0:
			result = min(mapped+0.2, 1.5*CLEARANCE)
	return result

static func _layer(tags) -> int:
	var layer = int(tags.get("layer", "0"))
	if is_road_tunnel(tags):
		return min(layer, -1)
	return clampi(max(layer, 1), 1, 5) if is_bridge(tags) or is_rail_bridge(tags) else layer

static func _is_path(way) -> bool:
	return way.tags.get("highway", "") in RoadNetwork.PATHS

# Corridors on upper floors carry a skybridge on at the same height
static func _is_upstairs(tags) -> bool:
	var level = tags.get("level", "")
	return level.is_valid_float() and float(level) > 0

static func _box(way, nodes) -> Rect2:
	var box = Rect2(nodes[way.refs[0]], Vector2.ZERO)
	for ref in way.refs:
		box = box.expand(nodes[ref])
	return box

# Returns distances and heights along every way that leaves the ground in or near a tile, by way id
# A tile only knows its neighbors, but high bridges reach farther. Tiles that share a corner get the same heights from the four maps around it, and each tile blends the heights of its corners
# Pass a bit mask of the CELLS that every way was found in
static func build_tile(ways: Dictionary, nodes: Dictionary, cells: Dictionary, size: float, scale: float, tunnel_ids: Dictionary, place: Vector2i, terrain = null) -> Dictionary:
	var views = [ ]
	for i in range(CORNERS.size()):
		var corner = CORNERS[i]
		var own = ways_at_corner(ways, cells, corner)
		# Tiles at the edge of the stored maps may know fewer ways
		var key = [ "bridges", place+corner, hash(own.keys()), hash(own.keys().map(func(id): return tunnel_ids.get(id))), terrain.level_key(i+1) if terrain != null else [ ] ]
		views.append(solve_once(key, build.bind(own, nodes, Rect2(size*Vector2(corner-Vector2i.ONE), 2.0*size*Vector2.ONE), scale, tunnel_ids, terrain.corner_view(i) if terrain != null else null)))
	var owners = find_owners(ways, nodes, size, scale)
	var result = { }
	for id in ways:
		var profiles = views.map(func(view): return view.get(id))
		if profiles.any(func(profile): return profile != null):
			var profile = blend(profiles, ways[id], nodes, size, owners)
			if Array(profile.heights).max() > 0.02 or Cuttings.is_cut(profile.heights):
				result[id] = profile
	return result

# Four tiles share every corner, and jobs that need the same one wait for the first
const MAX_RECENT_CORNERS = 80
static var recent_corners = { }
static var corner_lock = Mutex.new()

# Call this after maps changed
static func forget_corners():
	corner_lock.lock()
	recent_corners.clear()
	corner_lock.unlock()

# Returns the ways in the four tiles around a corner, in the same order for all of them
static func ways_at_corner(ways: Dictionary, cells: Dictionary, corner: Vector2i) -> Dictionary:
	var mask = 0
	for i in range(CELLS.size()):
		if CELLS[i].x in [ 0, 2*corner.x-1 ] and CELLS[i].y in [ 0, 2*corner.y-1 ]:
			mask |= 1 << i
	var ids = ways.keys().filter(func(id): return cells[id] & mask != 0)
	ids.sort()
	var result = { }
	for id in ids:
		result[id] = ways[id]
	return result

static func solve_once(key: Array, method: Callable) -> Dictionary:
	corner_lock.lock()
	var entry = recent_corners.get(key, { lock = Mutex.new() })
	recent_corners.erase(key)
	recent_corners[key] = entry
	if recent_corners.size() > MAX_RECENT_CORNERS:
		recent_corners.erase(recent_corners.keys()[0])
	corner_lock.unlock()
	entry.lock.lock()
	if !entry.has("profiles"):
		entry.profiles = method.call()
	entry.lock.unlock()
	return entry.profiles

# Joins platforms that are closer to each other than a gap to stations. Pass their points by their way id
static func group_platforms(platforms: Dictionary, gap: float) -> Array:
	var ids = platforms.keys()
	ids.sort()
	var groups = [ ]
	for id in ids:
		var box = Rect2(platforms[id][0], Vector2.ZERO)
		for p in platforms[id]:
			box = box.expand(p)
		var group = { box = box, platforms = [ { box = box, points = platforms[id] } ] }
		for other in groups.duplicate():
			if other.platforms.any(func(platform): return platform.box.grow(gap).intersects(box)):
				group.box = group.box.merge(other.box)
				group.platforms.append_array(other.platforms)
				groups.erase(other)
		groups.append(group)
	return groups

# Lists the stations around a tile that belong to one of its corners, because blending would tilt their platforms
static func find_owners(ways: Dictionary, nodes: Dictionary, size: float, scale: float) -> Array:
	var platforms = { }
	for id in ways:
		if ways[id].refs.size() > 1 and Platforms.is_platform(ways[id].tags):
			platforms[id] = PackedVector2Array(ways[id].refs.map(func(ref): return nodes[ref]))
	var result = [ ]
	for group in group_platforms(platforms, STATION_GAP*scale):
		group.corner = CORNERS.find(Vector2i((group.box.get_center()/size).round()))
		if group.corner >= 0:
			result.append(group)
	return result

# Every corner counts fully beside it and not at all on the opposite sides of the tile, and stations only follow the corner that owns them
static func blend(profiles: Array, way, nodes, size: float, owners: Array = [ ]) -> Dictionary:
	var box = _box(way, nodes)
	owners = owners.filter(func(station): return station.box.grow(OWNER_FADE).intersects(box, true))
	var places = { }
	for profile in profiles:
		if profile != null:
			for distance in profile.distances:
				places[snappedf(distance, 0.01)] = distance
	var order = places.keys()
	order.sort()
	var distances = PackedFloat32Array(order.map(func(key): return places[key]))
	var heights = PackedFloat32Array()
	var grounds = PackedFloat32Array()
	# Heights above the ground are zero where a corner doesn't list them, and all others need a corner that knows them
	var is_relative = profiles.any(func(profile): return profile != null and profile.has("grounds"))
	var segment = 0
	var start = 0.0
	var length = nodes[way.refs[0]].distance_to(nodes[way.refs[1]])
	for distance in distances:
		while segment < way.refs.size()-2 and start+length < distance:
			start += length
			segment += 1
			length = nodes[way.refs[segment]].distance_to(nodes[way.refs[segment+1]])
		var point = nodes[way.refs[segment]].lerp(nodes[way.refs[segment+1]], clamp((distance-start)/max(length, 0.001), 0.0, 1.0))
		var right = smoothstep(0.0, size, point.x)
		var bottom = smoothstep(0.0, size, point.y)
		var height = 0.0
		var ground = 0.0
		var total = 0.0
		var share = 0.0
		var owner = -1
		for station in owners:
			var near = 1.0-smoothstep(0.3*OWNER_FADE, OWNER_FADE, point.distance_to(point.clamp(station.box.position, station.box.end)))
			if near > share:
				share = near
				owner = station.corner
		for i in range(CORNERS.size()):
			var weight = maxf(lerpf((right if CORNERS[i].x == 1 else 1.0-right)*(bottom if CORNERS[i].y == 1 else 1.0-bottom), 1.0 if i == owner else 0.0, share), 0.000001)
			if profiles[i] != null:
				total += weight
				height += weight*height_at(profiles[i], distance)
				if is_relative:
					ground += weight*height_at(profiles[i], distance, "grounds")
		heights.append(height if is_relative else height/total)
		grounds.append(ground/total)
	return { distances = distances, heights = heights, grounds = grounds, is_bridge = is_bridge(way.tags) }

# Returns distances and heights along every way that leaves the ground in or near the area, by way id
static func build(ways: Dictionary, nodes: Dictionary, rect: Rect2, scale: float, tunnel_ids: Dictionary = { }, terrain = null) -> Dictionary:
	# Neighboring tiles only get the same heights when they go through the ways in the same order
	var order = ways.keys()
	order.sort()
	var sorted = { }
	for id in order:
		sorted[id] = ways[id]
	ways = sorted
	var bridges = ways.values().filter(func(way): return is_bridge(way.tags) and way.refs.size() > 1 and _box(way, nodes).grow(APPROACH*scale).intersects(rect))
	var tunnels = order.filter(func(id): return tunnel_ids.has(id)).map(func(id): return ways[id]).filter(func(way): return _box(way, nodes).grow(APPROACH*scale).intersects(rect))
	var rail_bridges = ways.values().filter(func(way): return is_rail_bridge(way.tags) and way.refs.size() > 1 and _box(way, nodes).grow(APPROACH*scale).intersects(rect))
	if bridges.is_empty() and tunnels.is_empty() and rail_bridges.is_empty():
		return { }
	var boxes = { }
	var uses = { }
	for way in ways.values():
		if (way.tags.has("highway") or way.tags.get("railway", "") in RAILWAYS) and way.refs.size() > 1 and !(way.tags.get("highway", "") in RoadNetwork.HIDDEN) and (way.tags.get("tunnel", "no") in [ "no", "" ] or way.tags.get("tunnel", "") == "building_passage" and way.tags.has("railway") or is_bridge(way.tags) or is_rail_bridge(way.tags) or tunnel_ids.has(way.id)) and way.tags.get("indoor", "no") != "yes":
			boxes[way.id] = _box(way, nodes)
			for ref in way.refs:
				uses[ref] = uses.get(ref, 0)+1
	var creeks = { }
	for way in ways.values():
		if Areas.is_creek(way):
			creeks[way.id] = _box(way, nodes)
	var crossings = _find_crossings(bridges, ways, boxes, creeks, nodes)
	crossings.append_array(_find_overlaps(tunnels.filter(func(way): return tunnel_ids[way.id] == 0), bridges, ways, boxes, nodes, scale))
	var roads = _make_graph(ways, boxes, uses, nodes, scale, bridges.filter(func(way): return !_is_path(way))+tunnels, false)
	_find_spans(roads, terrain, scale)
	var sinks = _find_sinks(roads, tunnel_ids, terrain, scale)
	var meetings = _find_meetings(roads, ways, scale)
	_link_merging_roads(roads, meetings, scale)
	_level_intersections(roads, meetings, scale)
	crossings = crossings.filter(func(crossing): return !crossing.has("is_along") or _can_separate(roads, crossing))
	# Tunnels stay on the ground unless they cross another one
	var grounded = { }
	for tunnel in tunnels:
		if roads.samples.has(tunnel.id) and !crossings.any(func(crossing): return crossing.bridge == tunnel.id):
			for index in roads.samples[tunnel.id].indexes:
				grounded[index] = 0.0
	var road_heights = _solve(roads, crossings, roads, null, grounded, _find_crosswalks(roads, ways, boxes), terrain, scale)
	var paths = _make_graph(ways, boxes, uses, nodes, scale, bridges+tunnels, true)
	var companions = _find_companions(paths, roads, road_heights, ways, boxes, nodes, scale)
	_find_spans(paths, terrain, scale, companions)
	# Paths meet every road at its height, and a ramp that is too long has to end at the street
	var street_refs = _find_street_refs(ways, boxes)
	var streets = { }
	var fixed = { }
	for ref in paths.ids:
		if roads.ids.has(ref) and road_heights[roads.ids[ref]]+roads.spans[roads.ids[ref]] > 0.02:
			fixed[paths.ids[ref]] = max(0.0, road_heights[roads.ids[ref]]+roads.spans[roads.ids[ref]]-paths.spans[paths.ids[ref]])
		elif street_refs.has(ref):
			fixed[paths.ids[ref]] = 0.0
			streets[paths.ids[ref]] = street_refs[ref]
	for id in paths.samples:
		if ways[id].tags.get("hall", "") == Stations.GROUND:
			for index in paths.samples[id].indexes:
				fixed[index] = 0.0
	for index in companions:
		fixed[index] = companions[index].height
	paths.held = companions
	for index in streets:
		_level_street(paths, index, _half_width(streets[index], scale), fixed)
	var path_heights = _solve(paths, crossings, roads, road_heights, fixed, [ ], terrain, scale)
	# Tracks come last, and roads keep their height where they cross them
	var rails = _make_graph(ways, boxes, uses, nodes, scale, rail_bridges, false, true)
	_find_spans(rails, terrain, scale)
	var rail_heights = PackedFloat32Array()
	if !rails.samples.is_empty():
		var fixed_rails = { }
		for ref in rails.ids:
			for graph in [ [ roads, road_heights ], [ paths, path_heights ] ]:
				if graph[0].ids.has(ref):
					fixed_rails[rails.ids[ref]] = graph[1][graph[0].ids[ref]]
			if !fixed_rails.has(rails.ids[ref]) and street_refs.has(ref):
				fixed_rails[rails.ids[ref]] = 0.0
		rail_heights = _solve(rails, _find_crossings(rail_bridges, ways, boxes, creeks, nodes), roads, road_heights, fixed_rails, [ ], terrain, scale)
		_align_tracks(rails, rail_heights, ways, fixed_rails, scale)
		var level = _level_stations(rails, rail_heights, ways, nodes, fixed_rails, scale)
		_soften_tracks(rails, rail_heights, ways, fixed_rails, level, _find_crossings(bridges+rail_bridges, ways, boxes, { }, nodes))
		_reach_platforms(paths, path_heights, rails, rail_heights, ways, nodes, fixed, scale)
		_place_floors(paths, path_heights, rails, rail_heights, ways, scale)
	_straighten_stairs(paths, path_heights, ways)
	# Paths that touch a street on its way down go along, and all others stay on top
	var road_depths = _find_depths(roads, _tunnel_depths(roads, tunnel_ids))
	var path_targets = { }
	for ref in paths.ids:
		if !road_depths.is_empty() and roads.ids.has(ref) and road_depths[roads.ids[ref]] > 0.02:
			path_targets[paths.ids[ref]] = road_depths[roads.ids[ref]]
	var path_depths = _find_depths(paths, path_targets)
	var result = { }
	for solution in [ [ roads, road_heights, road_depths, sinks ], [ paths, path_heights, path_depths, { } ], [ rails, rail_heights, PackedFloat32Array(), { } ] ]:
		var graph = solution[0]
		var all = solution[1]
		var depths = solution[2]
		for id in graph.samples:
			var samples = graph.samples[id]
			var heights = PackedFloat32Array()
			var grounds = PackedFloat32Array()
			for index in samples.indexes:
				heights.append(max(0.0, _ease(all[index])+graph.spans[index])-(0.0 if depths.is_empty() else _ease(depths[index]))-solution[3].get(index, 0.0))
				grounds.append(graph.grounds[index])
			if Array(heights).max() > 0.02 or Cuttings.is_cut(heights):
				result[id] = { distances = samples.distances, heights = heights, grounds = grounds, is_bridge = samples.is_bridge }
	return result

static func _above_sea(graph, heights: PackedFloat32Array, index: int) -> float:
	return graph.grounds[index]+graph.spans[index]+_ease(heights[index])

# Lists the segments of raised tracks by the squares that they come close to
static func _track_grid(rails, ways, reach: float) -> Dictionary:
	var grid = { }
	for id in rails.samples:
		var layer = _layer(ways[id].tags)
		if layer < 1:
			continue
		var indexes = rails.samples[id].indexes
		for i in range(indexes.size()-1):
			var box = Rect2(rails.points[indexes[i]], Vector2.ZERO).expand(rails.points[indexes[i+1]]).grow(reach)
			for x in range(floori(box.position.x/reach), floori(box.end.x/reach)+1):
				for y in range(floori(box.position.y/reach), floori(box.end.y/reach)+1):
					grid.get_or_add(Vector2i(x, y), [ ]).append([ indexes[i], indexes[i+1], layer, id ])
	return grid

# Returns the closest segment of every track around a place, each with how far along the segment the place lies
static func _tracks_near(p: Vector2, rails, grid: Dictionary, reach: float) -> Array:
	var best = { }
	for segment in grid.get(Vector2i((p/reach).floor()), [ ]):
		var from = rails.points[segment[0]]
		var along = rails.points[segment[1]]-from
		var share = (p-from).dot(along)/max(along.length_squared(), 0.0001)
		var distance = p.distance_to(from+clamp(share, 0.0, 1.0)*along)
		if share > -0.05 and share < 1.05 and distance < reach and distance < best.get(segment[3], [ INF ])[0]:
			best[segment[3]] = [ distance, segment[0], segment[1], clamp(share, 0.0, 1.0), segment[2], along.normalized() ]
	return best.values()

# Raises tracks to the highest one beside them, because they lie on the same bridge or in the same station
static func _align_tracks(rails, heights: PackedFloat32Array, ways, fixed: Dictionary, scale: float):
	var reach = TRACK_GAP*scale
	var grid = _track_grid(rails, ways, reach)
	var beside = { }
	var wanted = { }
	for id in rails.samples:
		var layer = _layer(ways[id].tags)
		var indexes = rails.samples[id].indexes
		for i in range(indexes.size()) if layer > 0 else [ ]:
			var index = indexes[i]
			var along = (rails.points[indexes[min(i+1, indexes.size()-1)]]-rails.points[indexes[max(i-1, 0)]]).normalized()
			beside.get_or_add(index, [ ]).append_array(_tracks_near(rails.points[index], rails, grid, reach).filter(func(track): return track[4] == layer and track[1] != index and track[2] != index and abs(track[5].dot(along)) > 0.9))
			wanted[index] = _above_sea(rails, heights, index)
	for turn in range(24):
		var is_done = true
		for index in beside:
			for track in beside[index]:
				var height = lerp(wanted.get(track[1], -INF), wanted.get(track[2], -INF), track[3])
				if height > wanted[index]+0.02:
					wanted[index] = height
					is_done = false
		if is_done:
			break
	var changes = { }
	for index in wanted:
		var change = wanted[index]-_above_sea(rails, heights, index)
		if change > 0.02:
			changes[index] = change
	_pull(rails, heights, changes, fixed, SLOPE)

# Trains stop on level tracks. Everything beside the platforms of a station goes up to its highest track
static func _level_stations(rails, heights: PackedFloat32Array, ways, nodes, fixed: Dictionary, scale: float) -> Dictionary:
	var reach = TRACK_GAP*scale
	var grid = _track_grid(rails, ways, reach)
	var groups = [ ]
	for way in ways.values() if !grid.is_empty() else [ ]:
		if !Platforms.is_platform(way.tags) or way.refs.size() < 2:
			continue
		var is_raised = max(int(way.tags.get("layer", "0")), int(way.tags.get("level", "0"))) > 0 or !(way.tags.get("bridge", "no") in [ "no", "" ])
		var members = { }
		for i in range(1, way.refs.size()):
			var from = nodes[way.refs[i-1]]
			var to = nodes[way.refs[i]]
			var steps = maxi(1, ceili(from.distance_to(to)/(STEP*scale)))
			for j in range(steps+1):
				for track in _tracks_near(from.lerp(to, float(j)/steps), rails, grid, reach if is_raised else PLATFORM_REACH*scale):
					members[track[1]] = true
					members[track[2]] = true
		if members.is_empty():
			continue
		for group in groups.duplicate():
			if members.keys().any(func(index): return group.has(index)):
				members.merge(group)
				groups.erase(group)
		groups.append(members)
	var changes = { }
	for group in groups:
		var tops = group.keys().map(func(index): return _above_sea(rails, heights, index))
		var top = tops.max()
		if top-tops.min() > MAX_STATION_RISE:
			continue
		for i in range(tops.size()):
			changes[group.keys()[i]] = top-tops[i]
	_pull(rails, heights, changes, fixed, STATION_SLOPE)
	return changes

# Holds viaducts up between stations and hills, because trains climb much less than the ground below them
static func _soften_tracks(rails, heights: PackedFloat32Array, ways, fixed: Dictionary, level: Dictionary, crossings: Array):
	var is_heavy = { }
	for id in rails.samples:
		if ways[id].tags.get("railway", "") in HEAVY_RAILWAYS:
			for index in rails.samples[id].indexes:
				is_heavy[index] = true
	# Level crossings, stations and tracks below a bridge stay where they are
	var limits = { }
	for index in fixed.keys()+level.keys():
		limits[index] = _above_sea(rails, heights, index)
	for crossing in crossings:
		if rails.samples.has(crossing.other):
			var index = _sample_at(rails.samples[crossing.other], crossing.other_distance)
			limits[index] = _above_sea(rails, heights, index)
	var tops = { }
	for index in is_heavy:
		if rails.on_bridge[index]:
			tops[index] = _above_sea(rails, heights, index)
	for list in [ [ limits, 1.0 ], [ tops, -1.0 ] ]:
		var values = list[0]
		var side = list[1]
		var queue = values.keys()
		queue.sort_custom(func(a, b): return side*values[a] < side*values[b])
		while !queue.is_empty():
			var next = { }
			for index in queue:
				for i in range(rails.to[index].size()):
					var other = rails.to[index][i]
					var slope = EMBANKMENT_SLOPE if side > 0.0 else HEAVY_SLOPE if rails.on_bridge[other] else EMBANKMENT_SLOPE
					var value = values[index]+side*slope*rails.cost[index][i]
					# Ramps end where they reach the ground
					if is_heavy.has(other) and side*value < side*values.get(other, side*INF)-0.01 and (side > 0.0 or value > _above_sea(rails, heights, other)+0.01):
						values[other] = value
						next[other] = true
			queue = next.keys()
	for index in tops:
		var top = min(tops[index], limits.get(index, INF))
		if top > _above_sea(rails, heights, index)+0.02:
			heights[index] = _height_for(rails, index, top)

# Moves the ends of walkways to the height of the platform that they lead to
static func _reach_platforms(paths, heights: PackedFloat32Array, rails, rail_heights: PackedFloat32Array, ways, nodes, fixed: Dictionary, scale: float):
	var reach = TRACK_GAP*scale
	var grid = _track_grid(rails, ways, reach)
	var changes = { }
	for way in ways.values() if !grid.is_empty() else [ ]:
		if !Platforms.is_platform(way.tags) or max(int(way.tags.get("layer", "0")), int(way.tags.get("level", "0"))) < 1:
			continue
		for ref in way.refs:
			if !paths.ids.has(ref) or !nodes.has(ref):
				continue
			var tracks = _tracks_near(nodes[ref], rails, grid, reach)
			if tracks.is_empty():
				continue
			var track = tracks.reduce(func(a, b): return b if b[0] < a[0] else a)
			var index = paths.ids[ref]
			changes[index] = lerp(_above_sea(rails, rail_heights, track[1]), _above_sea(rails, rail_heights, track[2]), track[3])+Platforms.HEIGHT-_above_sea(paths, heights, index)
	_pull(paths, heights, changes, fixed, PATH_SLOPE)

# Returns the height that a node needs to end up this far above the sea
static func _height_for(graph, index: int, height: float) -> float:
	height = height-graph.grounds[index]-graph.spans[index]
	return height+FLAT+0.5*FOOT if height > 0.5*FOOT else FLAT+sqrt(2.0*FOOT*max(height, 0.0))

# Floors of a station lie between the ground and the tracks, or level with the platforms
static func _place_floors(paths, heights: PackedFloat32Array, rails, rail_heights: PackedFloat32Array, ways, scale: float):
	var grounded = { }
	var floors = paths.samples.keys().filter(func(id): return ways[id].tags.get("hall", "") == Stations.FLOOR)
	if floors.is_empty():
		return
	for id in paths.samples:
		if ways[id].tags.get("hall", "") == Stations.GROUND:
			for index in paths.samples[id].indexes:
				grounded[index] = true
	var reach = FLOOR_REACH*scale
	var grid = _track_grid(rails, ways, reach)
	for id in floors:
		var share = float(ways[id].tags.hall_share)
		for index in paths.samples[id].indexes:
			var tracks = [ ] if grounded.has(index) else _tracks_near(paths.points[index], rails, grid, reach)
			if tracks.is_empty():
				continue
			var track = tracks.reduce(func(a, b): return b if b[0] < a[0] else a)
			var top = lerp(_above_sea(rails, rail_heights, track[1]), _above_sea(rails, rail_heights, track[2]), track[3])+Platforms.HEIGHT
			heights[index] = _height_for(paths, index, lerp(min(paths.grounds[index], top), top, share))

# Stairs in a hall climb at the same rate from one end to the other
static func _straighten_stairs(paths, heights: PackedFloat32Array, ways):
	for id in paths.samples:
		if ways[id].tags.get("hall", "") != Stations.STAIRS:
			continue
		var samples = paths.samples[id]
		var ends = [ 0, -1 ].map(func(i): return _above_sea(paths, heights, samples.indexes[i]))
		for i in range(1, samples.indexes.size()-1):
			var index = samples.indexes[i]
			heights[index] = _height_for(paths, index, lerp(ends[0], ends[1], samples.distances[i]/samples.distances[-1]))

# Changes some heights, and the places around them follow less and less. What's fixed elsewhere stays
static func _pull(graph, heights: PackedFloat32Array, changes: Dictionary, fixed: Dictionary, slope: float):
	for side in [ 1.0, -1.0 ]:
		var amounts = { }
		for index in changes:
			if side*changes[index] > 0.0:
				amounts[index] = side*changes[index]
		if amounts.is_empty():
			continue
		var limits = { }
		for index in fixed:
			if !changes.has(index):
				limits[index] = 0.0
		for list in [ [ amounts, -slope ], [ limits, TUNNEL_SLOPE ] ]:
			var values = list[0]
			var queue = values.keys()
			while !queue.is_empty():
				var next = { }
				for index in queue:
					for i in range(graph.to[index].size()):
						var other = graph.to[index][i]
						var value = values[index]+list[1]*graph.cost[index][i]
						if list[1] < 0 and value > max(values.get(other, 0.0), 0.0)+0.01 and !changes.has(other) or list[1] > 0 and value < min(values.get(other, INF), 12.0)-0.01:
							values[other] = value
							next[other] = true
				queue = next.keys()
		for index in amounts:
			# Heights near the ground fade out, and this skips that part
			var start = max(heights[index], FLAT+FOOT) if side > 0 else heights[index]
			heights[index] = max(0.0, start+side*min(amounts[index], limits.get(index, INF)))

# Paths on a bridge that run beside a road on the same bridge lie as high as that road. Returns the ground, span and height that each of their nodes takes over
static func _find_companions(paths, roads, road_heights, ways, boxes, nodes, scale: float) -> Dictionary:
	var result = { }
	var decks = roads.samples.keys().filter(func(id): return roads.samples[id].is_bridge)
	var widths = { }
	for id in paths.samples:
		var samples = paths.samples[id]
		if !samples.is_bridge:
			continue
		var layer = _layer(ways[id].tags)
		var half_width = _half_width(ways[id], scale)
		for deck in decks:
			if _layer(ways[deck].tags) != layer or !boxes[deck].grow(MAX_COMPANION*scale).intersects(boxes[id], true):
				continue
			var width = widths.get_or_add(deck, _half_width(ways[deck], scale))
			var reach = half_width+width+COMPANION_GAP*scale
			var found = { }
			var from = INF
			var to = -INF
			for i in range(samples.indexes.size()):
				var point = paths.points[samples.indexes[i]]
				if !boxes[deck].grow(reach).has_point(point):
					continue
				var place = _closest_place(point, ways[deck], nodes)
				var other = paths.points[samples.indexes[i+1 if i == 0 else i-1]]
				if place.offset > reach or place.is_end or abs(place.direction.dot((other-point).normalized())) < 0.9:
					continue
				found[samples.indexes[i]] = place
				from = min(from, samples.distances[i])
				to = max(to, samples.distances[i])
			if to-from < MIN_COMPANION*scale:
				continue
			var road = roads.samples[deck]
			for index in found:
				var place = found[index]
				if result.has(index) and result[index].offset-result[index].width < place.offset-width:
					continue
				var next = clampi(road.distances.bsearch(place.distance), 1, road.indexes.size()-1)
				var t = clamp(inverse_lerp(road.distances[next-1], road.distances[next], place.distance), 0.0, 1.0)
				var a = road.indexes[next-1]
				var b = road.indexes[next]
				result[index] = { offset = place.offset, width = width, ground = lerp(roads.grounds[a], roads.grounds[b], t), span = lerp(roads.spans[a], roads.spans[b], t), height = lerp(road_heights[a], road_heights[b], t) }
	return result

# Lists the places where people cross a road on foot or by bike without a bridge
static func _find_crosswalks(roads, ways, boxes) -> Array:
	var count = { }
	for id in boxes:
		var tags = ways[id].tags
		if _is_path(ways[id]) and "crossing" in [ tags.get("footway", ""), tags.get("cycleway", ""), tags.get("path", "") ] and !is_bridge(tags):
			var refs = ways[id].refs
			for i in range(refs.size()):
				# Paths that end at a road don't cross it
				count[refs[i]] = count.get(refs[i], 0)+(1 if i in [ 0, refs.size()-1 ] else 2)
	var street_refs = _find_street_refs(ways, boxes)
	return roads.ids.keys().filter(func(ref): return count.get(ref, 0) > 1 and street_refs.has(ref)).map(func(ref): return roads.ids[ref])

# Keeps a path on the ground across the whole width of a street
static func _level_street(paths, start: int, reach: float, fixed: Dictionary):
	var queue = [ start ]
	while !queue.is_empty():
		var index = queue.pop_back()
		if paths.points[index].distance_to(paths.points[start]) < reach:
			for other in paths.to[index]:
				if !fixed.has(other) and paths.on_bridge[other] == 0:
					fixed[other] = 0.0
					queue.append(other)

# Lists the nodes of roads on the ground with their road, except where a bridge for people passes above them
static func _find_street_refs(ways, boxes) -> Dictionary:
	var result = { }
	for id in boxes:
		var tags = ways[id].tags
		if tags.has("highway") and !_is_path(ways[id]) and !is_bridge(tags) and !is_road_tunnel(tags):
			for ref in ways[id].refs:
				result[ref] = ways[id]
	for id in boxes:
		var way = ways[id]
		if is_bridge(way.tags):
			for ref in way.refs.slice(1, -1) if _is_path(way) else way.refs:
				result.erase(ref)
	return result

static func _tunnel_depths(roads, tunnel_ids: Dictionary) -> Dictionary:
	var result = { }
	for id in tunnel_ids:
		if tunnel_ids[id] > 0 and roads.samples.has(id):
			for index in roads.samples[id].indexes:
				result[index] = max(result.get(index, 0.0), tunnel_ids[id]+FLAT+0.5*FOOT)
	return result

# Lets the streets around the given nodes come up to the ground, and returns an empty list when nothing lies below it
static func _find_depths(graph, targets: Dictionary) -> PackedFloat32Array:
	if targets.is_empty():
		return PackedFloat32Array()
	return _smooth(graph, _spread(graph, targets, { }, DIP_SLOPE), targets, PATH_SMOOTH_LENGTH if graph.for_paths else DIP_SMOOTH_LENGTH)

static func _ease(height: float) -> float:
	height = max(height-FLAT, 0.0)
	return height*height/(2.0*FOOT) if height < FOOT else height-0.5*FOOT

static func new_graph(step: float, for_paths: bool) -> Dictionary:
	return { points = PackedVector2Array(), to = [ ], cost = [ ], ids = { }, samples = { }, on_bridge = PackedByteArray(), step = step, for_paths = for_paths, held = { } }

# Heights of the nodes in held are final, and other fixed ones only are a minimum. Nodes lie where ways meet and at even distances between them, and bends in between don't count
static func _make_graph(ways, boxes, uses, nodes, scale, bridges, for_paths, for_rails = false) -> Dictionary:
	var step = PATH_STEP if for_paths else STEP
	var graph = new_graph(step, for_paths)
	var areas = bridges.map(func(way): return boxes[way.id].grow(APPROACH*scale)) if !bridges.is_empty() else [ ]
	for id in boxes:
		var way = ways[id]
		if way.tags.has("highway") == for_rails or way.tags.get("area", "no") == "yes" or _is_path(way) != for_paths:
			continue
		if areas.any(func(area): return area.intersects(boxes[id], true)):
			_add_to_graph(graph, way, nodes, uses, scale)
	return graph

static func _add_node(graph, point) -> int:
	graph.points.append(point)
	graph.to.append(PackedInt32Array())
	graph.cost.append(PackedFloat32Array())
	graph.on_bridge.append(0)
	return graph.points.size()-1

static func _connect(graph, a, b, cost):
	graph.to[a].append(b)
	graph.cost[a].append(cost)
	graph.to[b].append(a)
	graph.cost[b].append(cost)

static func _add_to_graph(graph, way, nodes, uses, scale):
	var is_up = is_bridge(way.tags) or is_rail_bridge(way.tags)
	var samples = { indexes = PackedInt32Array(), distances = PackedFloat32Array(), is_bridge = is_up, is_level = is_up or _is_upstairs(way.tags), ends = [ way.refs[0], way.refs[-1] ] }
	var factor = STAIRS if way.tags.get("highway", "") == "steps" or way.tags.get("level", "").contains(";") else 1.0
	var distance = 0.0
	var line = [ nodes[way.refs[0]] ]
	var line_distances = [ 0.0 ]
	for i in range(way.refs.size()):
		var ref = way.refs[i]
		if i > 0:
			distance += nodes[way.refs[i-1]].distance_to(nodes[ref])
			line.append(nodes[ref])
			line_distances.append(distance)
		if i > 0 and i < way.refs.size()-1 and uses[ref] < 2:
			continue
		if !graph.ids.has(ref):
			graph.ids[ref] = _add_node(graph, nodes[ref])
		if i > 0:
			var from = line_distances[0]
			var count = max(1, roundi((distance-from)/(graph.step*scale)))
			var segment = 0
			for j in range(1, count+1):
				var at = lerp(from, distance, float(j)/count)
				while segment < line.size()-2 and line_distances[segment+1] < at:
					segment += 1
				var index = graph.ids[ref] if j == count else _add_node(graph, line[segment].lerp(line[segment+1], inverse_lerp(line_distances[segment], line_distances[segment+1], at)))
				if index != samples.indexes[-1]:
					_connect(graph, samples.indexes[-1], index, max(factor*(distance-from)/count/scale, 0.1))
				samples.indexes.append(index)
				samples.distances.append(at)
			line = [ nodes[ref] ]
			line_distances = [ distance ]
		else:
			samples.indexes.append(graph.ids[ref])
			samples.distances.append(0.0)
	if samples.is_level:
		for index in samples.indexes:
			graph.on_bridge[index] = 1
	graph.samples[way.id] = samples

# Lists the roads that start or end at each node, seen from that node
static func _find_meetings(graph, ways, scale) -> Dictionary:
	var meetings = { }
	for id in graph.samples:
		var edges = RoadNetwork.lane_bounds(Lanes.parse(ways[id].tags, false), ways[id].tags, scale, false)
		var samples = graph.samples[id]
		for i in range(2):
			var ref = samples.ends[i]
			if !meetings.has(ref):
				meetings[ref] = [ ]
			var indexes = samples.indexes.duplicate()
			if i == 1:
				indexes.reverse()
			meetings[ref].append({ indexes = indexes, half_width = max(-edges[0], edges[-1]) })
	return meetings

# Lists the roads that pass each node without an end there, once for each direction
static func _find_passing(graph, ways, meetings, scale) -> Dictionary:
	var refs = { }
	for ref in meetings:
		refs[graph.ids[ref]] = ref
	var passing = { }
	for id in graph.samples:
		var indexes = graph.samples[id].indexes
		var half_width = 0.0
		for i in range(1, indexes.size()-1):
			if refs.has(indexes[i]):
				if half_width == 0.0:
					var edges = RoadNetwork.lane_bounds(Lanes.parse(ways[id].tags, false), ways[id].tags, scale, false)
					half_width = max(-edges[0], edges[-1])
				var back = indexes.slice(0, i+1)
				back.reverse()
				passing.get_or_add(refs[indexes[i]], [ ]).append_array([ { indexes = indexes.slice(i), half_width = half_width }, { indexes = back, half_width = half_width } ])
	return passing

# Makes roads level where they cross the width of another one, because the other one is level there too
# Roads in passing keep their own slope there, and only the streets that end at them get level
static func _level_intersections(graph, meetings, scale, passing = { }):
	for ref in meetings:
		var roads = meetings[ref]
		for road in roads:
			if road.indexes.size() < 2:
				continue
			var center = graph.points[road.indexes[0]]
			var direction = (graph.points[road.indexes[1]]-center).normalized()
			var reach = 0.0
			for other in roads+passing.get(ref, [ ]):
				if other.indexes.size() > 1:
					var across = abs(direction.cross((graph.points[other.indexes[1]]-center).normalized()))
					if across > 0.5:
						reach = max(reach, other.half_width/across+LEVEL_MARGIN*scale)
			for i in range(road.indexes.size()-1):
				var from = center.distance_to(graph.points[road.indexes[i]])
				var to = center.distance_to(graph.points[road.indexes[i+1]])
				if from >= reach or to <= from:
					break
				var part = (min(to, reach)-from)/(to-from)
				_scale_cost(graph, road.indexes[i], road.indexes[i+1], 1.0-0.9*part)
				_scale_cost(graph, road.indexes[i+1], road.indexes[i], 1.0-0.9*part)

static func _scale_cost(graph, from, to, factor):
	for i in range(graph.to[from].size()):
		if graph.to[from][i] == to and graph.cost[from][i] > 0:
			graph.cost[from][i] *= factor

# Keeps roads that split or merge at the same height for as long as they overlap
static func _link_merging_roads(graph, meetings, scale):
	for roads in meetings.values():
		for i in range(roads.size()):
			for j in range(i):
				var a = roads[i]
				var b = roads[j]
				var closest = 0
				var linked = -1
				for index in a.indexes.slice(1):
					var point = graph.points[index]
					while closest < b.indexes.size()-1 and point.distance_squared_to(graph.points[b.indexes[closest+1]]) < point.distance_squared_to(graph.points[b.indexes[closest]]):
						closest += 1
					if closest == 0 or point.distance_to(graph.points[b.indexes[closest]]) > a.half_width+b.half_width+scale:
						break
					# Points that aren't side by side would flatten one part of the slope and make the next one steeper
					var ahead = (graph.points[b.indexes[closest]]-graph.points[b.indexes[closest-1]]).normalized()
					if b.indexes[closest] != index and closest != linked and abs(ahead.dot(point-graph.points[b.indexes[closest]])) < 0.5*graph.step*scale:
						_connect(graph, index, b.indexes[closest], 0.0)
						linked = closest

# Lists where bridges cross something that lies on a lower layer
static func _find_crossings(bridges, ways, roads, creeks, nodes) -> Array:
	var result = [ ]
	var boxes = roads.merged(creeks)
	for bridge in bridges:
		if !roads.has(bridge.id):
			continue
		var layer = _layer(bridge.tags)
		for id in boxes:
			var other = ways[id]
			if id == bridge.id or !boxes[id].intersects(boxes[bridge.id], true) or _layer(other.tags) >= layer:
				continue
			var clearance = CREEK_CLEARANCE if creeks.has(id) else PATH_CLEARANCE if _is_path(other) else CLEARANCE
			var mapped = _mapped_clearance(other.tags)
			if mapped > 0:
				clearance = mapped
			if is_bridge(bridge.tags) and is_rail_bridge(other.tags):
				# The tracks below get their height after the roads
				clearance += BASE_HEIGHT
			var distance = 0.0
			for i in range(bridge.refs.size()-1):
				var a = nodes[bridge.refs[i]]
				var b = nodes[bridge.refs[i+1]]
				if boxes[id].intersects(Rect2(a, Vector2.ZERO).expand(b), true):
					var other_distance = 0.0
					for j in range(other.refs.size()-1):
						var c = nodes[other.refs[j]]
						var d = nodes[other.refs[j+1]]
						var point = null if other.refs[j] in [ bridge.refs[i], bridge.refs[i+1] ] or other.refs[j+1] in [ bridge.refs[i], bridge.refs[i+1] ] else Geometry2D.segment_intersects_segment(a, b, c, d)
						if point != null:
							result.append({ bridge = bridge.id, distance = distance+a.distance_to(point), other = id, other_distance = other_distance+c.distance_to(point), space = clearance+DECK, point = point })
						other_distance += c.distance_to(d)
				distance += a.distance_to(b)
	return result

static func _half_width(way, scale: float) -> float:
	var edges = RoadNetwork.lane_bounds(Lanes.parse(way.tags, false), way.tags, scale, false)
	return max(-edges[0], edges[-1])

# Lists the places where a way covers the whole width of a tunnel, and where a bridge runs along above another road
static func _find_overlaps(tunnels, bridges, ways, boxes, nodes, scale) -> Array:
	var result = [ ]
	var pairs = [ ]
	for tunnel in tunnels:
		for id in boxes:
			if boxes[tunnel.id].grow(20.0*scale).intersects(boxes[id], true) and ways[id].tags.has("highway") and _layer(ways[id].tags) > _layer(tunnel.tags):
				pairs.append([ ways[id], tunnel, true ])
	var stacked = bridges.filter(func(bridge): return !_is_path(bridge) and boxes.has(bridge.id))
	for bridge in stacked:
		var box = boxes[bridge.id].grow(20.0*scale)
		for other in stacked:
			var id = other.id
			if box.intersects(boxes[id], true):
				if _layer(other.tags) < _layer(bridge.tags):
					pairs.append([ bridge, ways[id], false ])
	var widths = { }
	var runs = [ ]
	for pair in pairs:
		var upper = pair[0]
		var lower = pair[1]
		for way in [ upper, lower ]:
			if !widths.has(way.id):
				widths[way.id] = _half_width(way, scale)
		var reach = widths[upper.id]+widths[lower.id]+scale if pair[2] else max(widths[upper.id], widths[lower.id])-MIN_STACKED*scale
		# Stacked bridges stay apart until their edges are clear of each other
		var clear = reach if pair[2] else widths[upper.id]+widths[lower.id]-EDGE*scale
		var run = null
		var distance = 0.0
		for i in range(upper.refs.size()-1):
			var from = nodes[upper.refs[i]]
			var to = nodes[upper.refs[i+1]]
			var length = from.distance_to(to)
			var steps = max(1, ceili(length/(0.5*STEP*scale)))
			if Rect2(from, Vector2.ZERO).expand(to).grow(clear).intersects(boxes[lower.id], true):
				for j in range(steps):
					var place = _closest_place(from.lerp(to, float(j)/steps), lower, nodes)
					var is_along = abs(place.direction.dot((to-from)/max(length, 0.001))) > 0.8
					# Roads that continue out of a tunnel don't pass above it
					var is_joined = place.is_end or !is_along and lower.refs.any(func(ref): return upper.refs.has(ref) and nodes[ref].distance_to(from.lerp(to, float(j)/steps)) < 2.0*reach)
					if place.offset < (max(widths[upper.id], widths[lower.id]) if is_along and pair[2] else clear) and (is_along or pair[2]) and !is_joined:
						var overlap = { bridge = upper.id, distance = distance+length*j/steps, other = lower.id, other_distance = place.distance, space = CLEARANCE+DECK }
						if is_along:
							overlap.is_along = true
						if pair[2]:
							result.append(overlap)
							continue
						if run == null:
							run = { overlaps = [ ], points = PackedVector2Array(), is_stacked = false }
							runs.append(run)
						run.overlaps.append(overlap)
						run.points.append(from.lerp(to, float(j)/steps))
						run.is_stacked = run.is_stacked or place.offset < reach
					else:
						run = null
			else:
				run = null
			distance += length
	# Bridges consist of many ways, and the next one goes on with the stack
	var stacks = runs.filter(func(other): return other.is_stacked)
	var next = 0
	while next < stacks.size():
		var stack = stacks[next]
		next += 1
		result.append_array(stack.overlaps)
		for other in runs:
			if !other.is_stacked and [ stack.points[0], stack.points[-1] ].any(func(end): return min(end.distance_to(other.points[0]), end.distance_to(other.points[-1])) < STEP*scale):
				other.is_stacked = true
				stacks.append(other)
	return result

static func _closest_place(point: Vector2, way, nodes) -> Dictionary:
	var result = { offset = INF, distance = 0.0, direction = Vector2.RIGHT, is_end = false }
	var distance = 0.0
	for i in range(way.refs.size()-1):
		var a = nodes[way.refs[i]]
		var b = nodes[way.refs[i+1]]
		var closest = Geometry2D.get_closest_point_to_segment(point, a, b)
		var offset = closest.distance_to(point)
		if offset < result.offset:
			result = { offset = offset, distance = distance+a.distance_to(closest), direction = (b-a).normalized(), is_end = (i == 0 and closest == a) or (i == way.refs.size()-2 and closest == b) }
		distance += a.distance_to(b)
	return result

# Tells whether two roads that overlap are far enough from where they join to run at different heights
static func _can_separate(graph, crossing) -> bool:
	if !graph.samples.has(crossing.bridge) or !graph.samples.has(crossing.other):
		return true
	var target = _sample_at(graph.samples[crossing.other], crossing.other_distance)
	var reached = { _sample_at(graph.samples[crossing.bridge], crossing.distance): 0.0 }
	if reached.has(target):
		return false
	var queue = reached.keys()
	while !queue.is_empty():
		var next = { }
		for index in queue:
			for i in range(graph.to[index].size()):
				var other = graph.to[index][i]
				var cost = reached[index]+graph.cost[index][i]
				if cost < 1.5*crossing.space/SLOPE and cost < reached.get(other, INF)-0.001:
					if other == target:
						return false
					reached[other] = cost
					next[other] = true
		queue = next.keys()
	return true

static func _sample_at(samples, distance) -> int:
	var i = clampi(samples.distances.bsearch(distance), 1, samples.indexes.size()-1)
	return samples.indexes[i if samples.distances[i]-distance < distance-samples.distances[i-1] else i-1]

# Finds smooth heights that leave enough space at every crossing, and lower roads come first when bridges cross each other
static func _solve(graph, crossings, lower, lower_heights, fixed, crosswalks: Array = [ ], terrain = null, scale = 1.0) -> PackedFloat32Array:
	var count = graph.points.size()
	var heights = PackedFloat32Array()
	heights.resize(count)
	if count == 0:
		return heights
	var base = _base_heights(graph, fixed)
	var needs = [ ]
	for crossing in crossings:
		if graph.samples.has(crossing.bridge):
			var samples = graph.samples[crossing.bridge]
			var center = _sample_at(samples, crossing.distance)
			if graph.held.has(center):
				continue
			var below = _sample_at(lower.samples[crossing.other], crossing.other_distance) if lower.samples.has(crossing.other) else -1
			var need = { index = center, below = below, space = crossing.space+FLAT+0.5*FOOT, extra = 0.0 }
			if terrain != null:
				# Bridges across a valley may have enough space already
				var road = lower.grounds[below]+lower.spans[below] if below >= 0 else terrain.smooth_at(crossing.point)/scale if crossing.has("point") else graph.grounds[center]
				need.space += road-graph.grounds[center]-graph.spans[center]
			needs.append(need)
	var level = fixed
	var passes = PASSES if !graph.for_paths else 2
	for turn in range(passes):
		var targets = base.duplicate()
		var known = heights if lower_heights == null else lower_heights
		for need in needs:
			# Smoothing takes some height away, and only that has to be added
			if turn > 0:
				need.extra += max(0.0, need.height-heights[need.index])
			need.height = max(0.0, need.space+(known[need.below] if need.below >= 0 else 0.0))
			targets[need.index] = max(targets.get(need.index, 0.0), need.height+need.extra)
		level = _keep_level(graph, needs, fixed, crosswalks)
		heights = _spread(graph, targets, level)
		if !graph.for_paths:
			_fill_dips(graph, heights)
		_come_down(graph, heights, needs, level, CROSSWALK_SLOPE, fixed)
		_come_down(graph, heights, needs, fixed)
		var length = PATH_SMOOTH_LENGTH if graph.for_paths else SMOOTH_LENGTH
		heights = _smooth(graph, _smooth(graph, heights, level, length), level, length)
	if !graph.for_paths:
		# Side streets still climb too fast to intersections on a ramp
		var targets = { }
		for index in range(count):
			if heights[index] > 0.01:
				targets[index] = heights[index]
		var spread = _spread(graph, targets, level)
		_come_down(graph, spread, needs, level, CROSSWALK_SLOPE, fixed)
		_come_down(graph, spread, needs, fixed)
		heights = _smooth(graph, spread, level, 0.4*SMOOTH_LENGTH)
	return heights

# Ramps only start to climb after a crosswalk when there's enough room for that
static func _keep_level(graph, needs: Array, fixed: Dictionary, crosswalks: Array) -> Dictionary:
	if crosswalks.is_empty():
		return fixed
	var targets = { }
	for need in needs:
		targets[need.index] = max(targets.get(need.index, 0.0), need.height+need.extra)
	var lowest = _spread(graph, targets, fixed, CROSSWALK_SLOPE)
	var result = fixed.duplicate()
	for index in crosswalks:
		if lowest[index] < 0.02 and !result.has(index):
			result[index] = 0.0
	return result

# Finds how far every bridge lies above the ground when it runs straight from one end to the other, in meters. All other heights come on top of that
static func _find_spans(graph, terrain, scale: float, companions = { }):
	graph.spans = PackedFloat32Array()
	graph.grounds = PackedFloat32Array()
	graph.spans.resize(graph.points.size())
	graph.grounds.resize(graph.points.size())
	if terrain == null:
		return
	graph.lines = _known_lines(graph, terrain)
	for index in range(graph.points.size()):
		graph.grounds[index] = graph.lines[index] if graph.lines.has(index) and !_is_off_ground(graph, index) else terrain.smooth_at(graph.points[index])/scale
		# Bridges keep to their line where the ground of another road beside them is higher
		if graph.on_bridge[index] and graph.lines.has(index):
			graph.grounds[index] = min(graph.grounds[index], graph.lines[index])
	var known = { }
	for index in companions:
		known[index] = companions[index].ground+companions[index].span
	var lines = graph.lines if !graph.lines.is_empty() else _straight_lines(graph, graph.on_bridge, known)
	for index in lines:
		if graph.on_bridge[index]:
			graph.spans[index] = max(0.0, lines[index]-graph.grounds[index])
	for index in companions:
		graph.grounds[index] = companions[index].ground
		graph.spans[index] = companions[index].span

# Returns the heights that road_profiles.gd found for the nodes of a graph, in meters above the sea
static func _known_lines(graph, terrain) -> Dictionary:
	var result = { }
	for id in graph.samples:
		var profile = terrain.profiles.get(id)
		if profile != null:
			var samples = graph.samples[id]
			for i in range(samples.indexes.size()):
				result[samples.indexes[i]] = height_at(profile, samples.distances[i])
	return result

static func _is_off_ground(graph, index: int) -> bool:
	return graph.on_bridge[index] == 1 and Array(graph.to[index]).all(func(other): return graph.on_bridge[other] == 1)

# Finds how far the hill above every tunnel reaches when the tunnel runs straight from one end to the other, in meters
static func _find_sinks(graph, tunnel_ids: Dictionary, terrain, scale: float) -> Dictionary:
	var result = { }
	if terrain == null:
		return result
	for id in tunnel_ids:
		if tunnel_ids[id] > 0 and graph.samples.has(id):
			for index in graph.samples[id].indexes.slice(1, -1):
				graph.grounds[index] = terrain.smooth_at(graph.points[index])/scale
				result[index] = max(-MAX_RISE, graph.grounds[index]-graph.lines.get(index, graph.grounds[index]))
	return result

# Returns the heights of straight lines through all chosen nodes, from the ground at one end to the ground at the other
# Nodes with a known height count as ends too
static func _straight_lines(graph, is_chosen: PackedByteArray, known = { }) -> Dictionary:
	var result = { }
	var ends = range(graph.points.size()).filter(func(index): return is_chosen[index] and Array(graph.to[index]).any(func(other): return !is_chosen[other] or known.has(index) and !known.has(other)))
	var totals = { }
	var sums = { }
	for end in ends:
		# Each end counts more the closer it is, which makes a straight line between two of them
		var distances = { end: 0.01 }
		var queue = [ end ]
		while !queue.is_empty():
			var next = { }
			for index in queue:
				for i in range(graph.to[index].size()):
					var other = graph.to[index][i]
					var distance = distances[index]+max(graph.cost[index][i], 0.01)
					if is_chosen[other] and distance < distances.get(other, INF)-0.001:
						distances[other] = distance
						if !ends.has(other):
							next[other] = true
			queue = next.keys()
		for index in distances:
			totals[index] = totals.get(index, 0.0)+1.0/distances[index]
			sums[index] = sums.get(index, 0.0)+known.get(end, graph.grounds[end])/distances[index]
	for index in totals:
		if !ends.has(index):
			result[index] = sums[index]/totals[index]
	return result

# Bridges rise from their ends towards a usual height, and skybridges between buildings have no ends
static func _base_heights(graph, fixed) -> Dictionary:
	var slope = PATH_SLOPE if graph.for_paths else SLOPE
	var result = { }
	var queue = [ ]
	for index in range(graph.points.size()):
		if graph.on_bridge[index]:
			result[index] = max(0.0, BASE_HEIGHT-graph.spans[index])
			for other in graph.to[index]:
				if !graph.on_bridge[other]:
					result[index] = 0.0
					queue.append(index)
					break
	while !queue.is_empty():
		var next = { }
		for index in queue:
			for i in range(graph.to[index].size()):
				var other = graph.to[index][i]
				var height = result[index]+slope*graph.cost[index][i]
				if graph.on_bridge[other] and height < result[other]-0.001:
					result[other] = height
					next[other] = true
		queue = next.keys()
	for index in fixed:
		result[index] = fixed[index]
	return result

# Lowers the road on all sides of its high points, and what's fixed to the ground stays there
static func _spread(graph, targets: Dictionary, fixed: Dictionary, steepest = 0.0) -> PackedFloat32Array:
	var slope = steepest if steepest > 0 else PATH_SLOPE if graph.for_paths else SLOPE
	var heights = PackedFloat32Array()
	heights.resize(graph.points.size())
	for index in targets:
		heights[index] = targets[index] if fixed.get(index, 1.0) > 0 else 0.0
	for index in graph.held:
		heights[index] = fixed.get(index, heights[index])
	# Starting at the top visits most nodes only once
	var queue = targets.keys()
	queue.sort_custom(func(a, b): return targets[a] > targets[b])
	while !queue.is_empty():
		var next = { }
		for index in queue:
			var to = graph.to[index]
			var cost = graph.cost[index]
			for i in range(to.size()):
				var height = heights[index]-slope*cost[i]
				if height > heights[to[i]]+0.001 and fixed.get(to[i], 1.0) > 0 and !graph.held.has(to[i]):
					heights[to[i]] = height
					next[to[i]] = true
		queue = next.keys()
	return heights

# Lowers the roads on the way to a tunnel or crosswalk and the paths on the way to a street, except where they cross something. What's in known stays out of it
static func _come_down(graph, heights: PackedFloat32Array, needs: Array, fixed: Dictionary, slope = TUNNEL_SLOPE, known: Dictionary = { }):
	var limits = { }
	for index in fixed:
		if fixed[index] == 0 and !known.has(index):
			limits[index] = 0.0
	if limits.is_empty():
		return
	var queue = limits.keys()
	while !queue.is_empty():
		var next = { }
		for index in queue:
			for i in range(graph.to[index].size()):
				var other = graph.to[index][i]
				var limit = limits[index]+slope*graph.cost[index][i]
				if limit < heights[other] and limit < limits.get(other, INF)-0.001:
					limits[other] = limit
					next[other] = true
		queue = next.keys()
	var targets = { }
	# Paths keep the height of a raised street that they touch
	for index in fixed:
		if fixed[index] > 0:
			targets[index] = fixed[index]
	for need in needs:
		targets[need.index] = max(targets.get(need.index, 0.0), need.height+(need.extra if graph.for_paths else 0.0))
	var lowest = _spread(graph, targets, fixed, TUNNEL_SLOPE)
	for index in limits:
		heights[index] = max(min(heights[index], limits[index]), lowest[index])

# Takes the highest value nearby and then the lowest of those, which leaves everything but narrow dips as it was
static func _fill_dips(graph, heights: PackedFloat32Array):
	var high = [ ]
	for index in range(heights.size()):
		if heights[index] > HIGH or graph.on_bridge[index]:
			high.append(index)
	var filled = heights.duplicate()
	var rounds = roundi(0.5*DIP_LENGTH/graph.step)
	for turn in range(2*rounds):
		var next = filled.duplicate()
		for index in high:
			var value = filled[index]
			for other in graph.to[index]:
				if turn < rounds:
					value = max(value, filled[other])
				elif heights[other] > HIGH or graph.on_bridge[other]:
					value = min(value, filled[other])
			next[index] = value
		filled = next
	for index in high:
		heights[index] = max(heights[index], filled[index])
	_hold_bridges_up(graph, heights)

# Long bridges stay at the height of their lower crest between two crests and don't come down to the river
static func _hold_bridges_up(graph, heights: PackedFloat32Array):
	for chain in _bridge_chains(graph):
		# Counts from the sea, or from the ground on flat maps
		var decks = chain.map(func(index): return heights[index]+graph.spans[index]+graph.grounds[index])
		var from_start = PackedFloat32Array()
		var top = -INF
		for deck in decks:
			top = max(top, deck)
			from_start.append(top)
		top = -INF
		for i in range(chain.size()-1, -1, -1):
			top = max(top, decks[i])
			heights[chain[i]] += min(top, from_start[i])-decks[i]

# Lists the nodes of every bridge in order, and the straightest way goes on where ramps join
static func _bridge_chains(graph) -> Array:
	if graph.has("chains"):
		return graph.chains
	graph.chains = [ ]
	var open = { }
	for index in range(graph.points.size()):
		if graph.on_bridge[index]:
			open[index] = true
	for first in range(graph.points.size()):
		if !open.erase(first):
			continue
		var chain = [ first ]
		for turn in range(2):
			while true:
				var last = chain[-1]
				var heading = (graph.points[last]-graph.points[chain[-2]]).normalized() if chain.size() > 1 else Vector2.ZERO
				var next = -1
				var straightest = 0.7 if chain.size() > 1 else -1.0
				for other in graph.to[last]:
					var share = heading.dot((graph.points[other]-graph.points[last]).normalized())
					if open.has(other) and share > straightest:
						straightest = share
						next = other
				if next == -1:
					break
				open.erase(next)
				chain.append(next)
			chain.reverse()
		if chain.size() > 2:
			graph.chains.append(chain)
	return graph.chains

# Rounds off everything that's shorter than the length, and fixed heights stay
static func _smooth(graph, heights: PackedFloat32Array, fixed: Dictionary, length: float) -> PackedFloat32Array:
	var strength = length*length/(graph.step*graph.step)
	var active = { }
	var edge = [ ]
	for index in range(heights.size()):
		if heights[index] > 0:
			active[index] = true
			edge.append(index)
	for turn in range(ceili(3.0*length/graph.step)):
		var next = [ ]
		for index in edge:
			for other in graph.to[index]:
				if !active.has(other):
					active[other] = true
					next.append(other)
		edge = next
	# Every height is the average of its own target and its neighbors
	var weights = { }
	var totals = { }
	var sums = { }
	for index in active:
		if fixed.has(index):
			continue
		var total = 1.0
		var sum = heights[index]
		var row = { }
		var through = _through_roads(graph, heights, index)
		for i in range(graph.cost[index].size()):
			var other = graph.to[index][i]
			# Roads that overlap have no distance between them and stay together
			var weight = strength*min(graph.step/max(graph.cost[index][i], 0.1), 10.0)*(1.0 if through[i] else SIDE_WEIGHT)
			total += weight
			if fixed.has(other) or !active.has(other):
				sum += weight*heights[other]
			else:
				row[other] = row.get(other, 0.0)+weight
		weights[index] = row
		totals[index] = total
		sums[index] = sum
	var result = heights.duplicate()
	var solved = _balance(weights, totals, sums)
	for index in solved:
		result[index] = max(solved[index], 0.0)
	return result

# Solves total*height = sum+weighted heights of the neighbors for all nodes at once, and uses up its arguments
# Neighboring tiles only agree at their border because this is exact, and it's fast because most nodes have two neighbors
static func _balance(weights: Dictionary, totals: Dictionary, sums: Dictionary) -> Dictionary:
	var waiting = [ [ ], [ ], [ ] ]
	for index in weights:
		var count = weights[index].size()
		while waiting.size() <= count:
			waiting.append([ ])
		waiting[count].append(index)
	var order = [ ]
	var done = { }
	var count = 0
	while count < waiting.size():
		if waiting[count].is_empty():
			count += 1
			continue
		var index = waiting[count].pop_back()
		if done.has(index) or weights[index].size() != count:
			continue
		# The neighbors take over what this node contributes, and it comes back at the end
		done[index] = true
		order.append(index)
		var row = weights[index]
		for other in row:
			var other_row = weights[other]
			var share = other_row[index]/totals[index]
			other_row.erase(index)
			sums[other] += share*sums[index]
			totals[other] -= share*row[other]
			for third in row:
				if third != other:
					other_row[third] = other_row.get(third, 0.0)+share*row[third]
			var size = other_row.size()
			while waiting.size() <= size:
				waiting.append([ ])
			waiting[size].append(other)
			count = min(count, size)
	var result = { }
	for i in range(order.size()-1, -1, -1):
		var index = order[i]
		var sum = sums[index]
		for other in weights[index]:
			sum += weights[index][other]*result[other]
		result[index] = sum/totals[index]
	return result

# Tells which neighbors of an intersection lie on the road that comes down a ramp, and side streets have to follow its height
static func _through_roads(graph, heights, index) -> Array:
	var to = graph.to[index]
	var result = [ ]
	result.resize(to.size())
	result.fill(true)
	if to.size() < 3:
		return result
	var highest = 0
	for i in range(to.size()):
		if graph.cost[index][i] > 0 and heights[to[i]] > heights[to[highest]] or graph.cost[index][highest] == 0:
			highest = i
	var direction = (graph.points[to[highest]]-graph.points[index]).normalized()
	for i in range(to.size()):
		result[i] = graph.cost[index][i] == 0 or abs(direction.dot((graph.points[to[i]]-graph.points[index]).normalized())) > 0.75
	return result

# Returns the height at a distance along a profile from build
static func height_at(profile: Dictionary, distance: float, key = "heights") -> float:
	var i = clampi(profile.distances.bsearch(distance)-1, 0, profile.distances.size()-2)
	var t = clamp(inverse_lerp(profile.distances[i], profile.distances[i+1], distance), 0.0, 1.0)
	return lerp(profile[key][i], profile[key][i+1], t)
