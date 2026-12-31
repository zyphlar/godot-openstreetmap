extends RefCounted

# Works out how high roads and tracks run through the hills, in meters above the sea. The ground gets filled or cut to match them, and bridges and tunnels go straight from one end to the other
# terrain.gd uses the result to shape the ground, and elevation.gd adds the ramps that bridges need on top

const Elevation = preload("res://addons/openstreetmap/elevation.gd")
const RoadNetwork = preload("res://addons/openstreetmap/road_network.gd")
const Lanes = preload("res://addons/openstreetmap/thirdparty/osm2lanes/lanes.gd")

# Heights are sampled this often along a road, in meters
const STEP = 10.0
# The ground stays this far below the roads on it, in meters. Curbs hide that step, and these small roads without curbs would seem to float
const BELOW_ROAD = 0.12
const BELOW_CURBLESS = 0.02
const CURBLESS = [ "service", "track" ]
# Hills shorter than this get leveled, in meters. Larger numbers make a road smoother and its banks higher
const LENGTHS = { "motorway": 150.0, "trunk": 130.0, "primary": 90.0, "secondary": 75.0, "tertiary": 60.0, "service": 30.0 }
const OTHER_LENGTH = 45.0
const TRACK_LENGTH = 150.0
# The second round only takes the edge off the ends of bridges and tunnels
const SECOND_ROUND = 0.5
# How much the ground counts at the end of a bridge, where the pictures often show the valley already, and on the bridge itself. Ends count too when the road after them is on an unknown tile
const END_WEIGHT = 0.15
const SPAN_WEIGHT = 0.0002
# Bridges that end this far below their highest end go on beyond the known tiles, in meters
const LOW_END = 12.0
# Samples that lie this close to a straight line are left out, in meters
const TOLERANCE = 0.03
const TRACK_WIDTH = 3.4
# Paths this close to the edge of a road follow it, unless they lie higher or lower than the second number. Both are in meters
const PATH_REACH = 5.0
const MAX_PATH_STEP = 4.0
# Roads get a new height this often, in meters
const STATION = 7.0
# Roads that go down farther than this open the ground, in meters
const MAX_SINK = 0.3
# Tracks follow the ground or street, unless it falls away below them. They get support between these two heights, in meters
const RAIL_GAPS = [ 0.3, 0.9 ]
# Roads below a bridge go down with these slopes where raising the bridge would move more junctions, and never farther than the last number in meters
const CUT_SLOPE = 0.07
const LARGE_CUT_SLOPE = 0.04
const MIN_CUT = 0.8
const MAX_CUT = 6.5
# Bridges stay low when at least this many junctions would go up with them
const MOVED_JUNCTIONS = 3.0
# Roads beside each other share their height where they overlap by at least this much, unless one runs higher than the second number. Both are in meters
const OVERLAP = 0.4
const MAX_OVERLAP_STEP = 1.5
# Neighboring tiles have to know the heights this far beyond their border
const MARGIN = 60.0
# Tunnels with this much of a hill above them run straight from one end to the other, in meters
const DEEP_TUNNEL = 15.0
const TUNNEL_WEIGHT = 100.0

static func is_track(tags: Dictionary) -> bool:
	return tags.get("railway", "") in Elevation.RAILWAYS and !tags.has("highway")

static func has_profile(way: Dictionary) -> bool:
	var tags = way.tags
	if way.refs.size() < 2 or tags.get("area", "no") == "yes" or tags.get("indoor", "no") == "yes":
		return false
	if is_track(tags):
		return tags.get("tunnel", "no") in [ "no", "", "building_passage" ] and Elevation._layer(tags) > Elevation.DEEP_LAYER
	return tags.has("highway") and !(tags.highway in RoadNetwork.HIDDEN+RoadNetwork.PATHS)

# Tells whether a way carries its own ground
static func is_on_ground(tags: Dictionary) -> bool:
	return !Elevation.is_bridge(tags) and !Elevation.is_rail_bridge(tags) and tags.get("tunnel", "no") != "yes"

static func _length_of(tags: Dictionary) -> float:
	if is_track(tags):
		return TRACK_LENGTH
	return LENGTHS.get(tags.highway.trim_suffix("_link"), OTHER_LENGTH)*(0.6 if tags.highway.ends_with("_link") else 1.0)

# Returns the profiles of a tile by way id, and those of its four corners. Tiles that share a corner get the same result there, and each tile blends its corners
static func build(ways: Dictionary, nodes: Dictionary, cells: Dictionary, size: float, scale: float, place: Vector2i, terrain) -> Dictionary:
	var own = { }
	for id in ways:
		if has_profile(ways[id]):
			own[id] = ways[id]
	var corners = [ ]
	for i in range(Elevation.CORNERS.size()):
		var corner = Elevation.CORNERS[i]
		var known = Elevation.ways_at_corner(own, cells, corner)
		corners.append(Elevation.solve_once([ "roads", place+corner, hash(known.keys()), terrain.level_key(i+1) ], _solve.bind(known, nodes, scale, terrain.natural_at.bind(i+1))))
	var tile = { }
	for id in own:
		var views = corners.map(func(corner): return corner.get(id))
		if views.any(func(view): return view != null):
			tile[id] = Elevation.blend(views, own[id], nodes, size)
	return { tile = tile, corners = corners }

static func _solve(ways: Dictionary, nodes: Dictionary, scale: float, natural_at: Callable) -> Dictionary:
	var uses = { }
	for way in ways.values():
		for ref in way.refs:
			uses[ref] = uses.get(ref, 0)+1
	var graph = Elevation.new_graph(STEP, false)
	for way in ways.values():
		Elevation._add_to_graph(graph, way, nodes, uses, scale)
	var count = graph.points.size()
	if count == 0:
		return { }
	# Every node has the length of its smoothest road, and is off the ground when all of its roads are
	var lengths = PackedFloat32Array()
	lengths.resize(count)
	var is_free = PackedByteArray()
	is_free.resize(count)
	is_free.fill(1)
	var is_up = PackedByteArray()
	is_up.resize(count)
	for id in graph.samples:
		var length = _length_of(ways[id].tags)
		var on_ground = is_on_ground(ways[id].tags)
		for index in graph.samples[id].indexes:
			lengths[index] = max(lengths[index], length)
			if on_ground:
				is_free[index] = 0
			else:
				is_up[index] = 1
	var roads = { }
	for id in graph.samples:
		if !is_track(ways[id].tags):
			roads[id] = graph.samples[id]
	var all = graph.samples
	graph.samples = roads
	var junctions = PackedByteArray()
	for index in range(count):
		junctions.append(1 if graph.to[index].size() > 2 else 0)
	var meetings = Elevation._find_meetings(graph, ways, scale)
	Elevation._link_merging_roads(graph, meetings, scale)
	Elevation._level_intersections(graph, meetings, scale, Elevation._find_passing(graph, ways, meetings, scale))
	graph.samples = all
	var heights = PackedFloat32Array()
	for index in range(count):
		heights.append(natural_at.call(graph.points[index])/scale)
	var tunnels = _straighten_tunnels(graph, heights, ways)
	var unknown = _find_unknown_ends(graph, heights, is_free, tunnels.ends)
	heights = _smooth(graph, heights, lengths, 1.0, func(index): return TUNNEL_WEIGHT if tunnels.ends.has(index) else 1.0 if tunnels.deep.has(index) else SPAN_WEIGHT if is_free[index] and (graph.to[index].size() > 1 or unknown.has(index)) else END_WEIGHT if is_up[index] else 1.0)
	var pairs = _find_overlaps(graph, roads, ways, scale)
	_cut_below_bridges(graph, heights, junctions, ways, nodes, roads, scale)
	_join_paths(graph, heights, ways, scale)
	heights = _smooth(graph, heights, lengths, SECOND_ROUND, func(_index): return 1.0, pairs.filter(func(pair): return abs(heights[pair[0]]-heights[pair[1]]) < MAX_OVERLAP_STEP))
	var result = { }
	for id in graph.samples:
		var samples = graph.samples[id]
		result[id] = { distances = samples.distances, heights = PackedFloat32Array(Array(samples.indexes).map(func(index): return heights[index])) }
	return result

# Tunnels don't follow the hill above them. Returns the places deep below one, and the ends of tunnels without a known road behind them
static func _straighten_tunnels(graph, heights: PackedFloat32Array, ways: Dictionary) -> Dictionary:
	var is_below = PackedByteArray()
	is_below.resize(heights.size())
	for id in graph.samples:
		if ways[id].tags.get("tunnel", "no") == "yes":
			for index in graph.samples[id].indexes:
				is_below[index] = 1
	var result = { deep = { }, ends = { } }
	if !is_below.has(1):
		return result
	# Tiles in the middle of a long tunnel don't know the roads at its ends
	var ends = { }
	for index in range(heights.size()):
		if is_below[index] == 1 and graph.to[index].size() == 1:
			ends[index] = heights[index]
	graph.grounds = heights
	var lines = Elevation._straight_lines(graph, is_below, ends)
	graph.erase("grounds")
	for index in lines:
		if heights[index]-lines[index] > DEEP_TUNNEL:
			heights[index] = lines[index]
			result.deep[index] = true
	# Shallow tunnels keep the smooth line of the streets around them
	if !result.deep.is_empty():
		result.ends = ends
	return result

# Digs roads into the ground below bridges that have too little room and would raise the streets around them
static func _cut_below_bridges(graph, heights: PackedFloat32Array, junctions: PackedByteArray, ways: Dictionary, nodes: Dictionary, roads: Dictionary, scale: float):
	var boxes = { }
	for id in roads:
		boxes[id] = Elevation._box(ways[id], nodes)
	var bridges = roads.keys().filter(func(id): return Elevation.is_bridge(ways[id].tags)).map(func(id): return ways[id])
	var cuts = { }
	for crossing in Elevation._find_crossings(bridges, ways, boxes, { }, nodes):
		if !is_on_ground(ways[crossing.other].tags):
			continue
		var above = Elevation._sample_at(roads[crossing.bridge], crossing.distance)
		var below = Elevation._sample_at(roads[crossing.other], crossing.other_distance)
		var missing = min(crossing.space+Elevation.FLAT+0.5*Elevation.FOOT-heights[above]+heights[below], MAX_CUT)
		if missing < MIN_CUT:
			continue
		var is_large = ways[crossing.other].tags.highway.trim_suffix("_link") in Elevation.LEVEL_TUNNELS
		var raised = _changes_around(graph, above, missing, Elevation.SLOPE)
		var lowered = _changes_around(graph, below, missing, LARGE_CUT_SLOPE if is_large else CUT_SLOPE)
		var sum = func(changes): return changes.keys().reduce(func(total, index): return total+(changes[index] if junctions[index] == 1 else 0.0), 0.0)
		# Bridges with ramps of their own keep climbing, and only those between intersections at street level leave it to the road below
		if lowered.has(above) or sum.call(raised) < MOVED_JUNCTIONS*missing or sum.call(lowered) > 0.5*sum.call(raised):
			continue
		for index in lowered:
			cuts[index] = max(cuts.get(index, 0.0), lowered[index])
	for index in cuts:
		heights[index] -= cuts[index]

# Lists pairs of places on two roads that run beside each other and overlap, although they don't meet there
static func _find_overlaps(graph, roads: Dictionary, ways: Dictionary, scale: float) -> Array:
	var cell = 30.0*scale
	var grid = { }
	var halves = { }
	for id in roads:
		if !is_on_ground(ways[id].tags) or Elevation._is_path(ways[id]):
			continue
		halves[id] = Elevation._half_width(ways[id], scale)
		var indexes = roads[id].indexes
		for i in range(indexes.size()):
			var along = (graph.points[indexes[min(i+1, indexes.size()-1)]]-graph.points[indexes[max(i-1, 0)]]).normalized()
			grid.get_or_add(Vector2i((graph.points[indexes[i]]/cell).floor()), [ ]).append([ id, indexes[i], along ])
	var result = [ ]
	for square in grid:
		for own in grid[square]:
			var p = graph.points[own[1]]
			# Only the closest place on every other road counts
			var closest = { }
			for x in range(-1, 2):
				for y in range(-1, 2):
					for other in grid.get(square+Vector2i(x, y), [ ]):
						if other[0] <= own[0] or abs(other[2].dot(own[2])) < 0.9:
							continue
						var step = graph.points[other[1]]-p
						if abs(step.dot(own[2])) < 0.55*STEP*scale and abs(step.cross(own[2])) < halves[own[0]]+halves[other[0]]-OVERLAP*scale and (!closest.has(other[0]) or step.length() < closest[other[0]][0]):
							closest[other[0]] = [ step.length(), other[1] ]
			for id in closest:
				var index = closest[id][1]
				if index != own[1] and !(index in graph.to[own[1]]):
					result.append([ own[1], index ])
	return result

# Returns how far every place around another one moves along with it, when roads have the given slope from there on
static func _changes_around(graph, start: int, change: float, slope: float) -> Dictionary:
	var result = { start: change }
	var queue = [ start ]
	while !queue.is_empty():
		var next = { }
		for index in queue:
			for i in range(graph.to[index].size()):
				var other = graph.to[index][i]
				var left = result[index]-slope*graph.cost[index][i]
				if left > result.get(other, 0.0)+0.001:
					result[other] = left
					next[other] = true
		queue = next.keys()
	return result

# Lists the places where a bridge seems to end far below its other ends. It goes on there on a tile that nobody here knows, and the water below doesn't count
static func _find_unknown_ends(graph, heights: PackedFloat32Array, is_free: PackedByteArray, tunnel_ends: Dictionary) -> Dictionary:
	var result = { }
	var seen = { }
	for start in range(heights.size()):
		if !is_free[start] or graph.to[start].size() != 1 or seen.has(start):
			continue
		var ends = [ ]
		var highest = -INF
		var queue = [ start ]
		seen[start] = true
		while !queue.is_empty():
			var index = queue.pop_back()
			if !is_free[index] or graph.to[index].size() == 1:
				highest = max(highest, heights[index])
				ends.append(index)
				if !is_free[index]:
					continue
			for other in graph.to[index]:
				if !seen.has(other):
					seen[other] = true
					queue.append(other)
		for index in ends:
			if is_free[index] and !tunnel_ends.has(index) and heights[index] < highest-LOW_END:
				result[index] = true
	return result

# Paths beside a road lie as high as the road, unless a wall or bank separates them
static func _join_paths(graph, heights: PackedFloat32Array, ways: Dictionary, scale: float):
	var cell = 40.0*scale
	var roads = { }
	var on_road = { }
	for id in graph.samples:
		var tags = ways[id].tags
		if is_track(tags) or Elevation._is_path(ways[id]) or !is_on_ground(tags):
			continue
		var bounds = RoadNetwork.lane_bounds(Lanes.parse(tags, false), tags, scale, false)
		var half = max(-bounds[0], bounds[-1])
		var indexes = graph.samples[id].indexes
		for i in range(indexes.size()):
			on_road[indexes[i]] = true
			if i > 0:
				var box = Rect2(graph.points[indexes[i-1]], Vector2.ZERO).expand(graph.points[indexes[i]]).grow(half+PATH_REACH*scale)
				for x in range(floori(box.position.x/cell), floori(box.end.x/cell)+1):
					for y in range(floori(box.position.y/cell), floori(box.end.y/cell)+1):
						roads.get_or_add(Vector2i(x, y), [ ]).append([ indexes[i-1], indexes[i], half ])
	for id in graph.samples:
		if is_track(ways[id].tags) or !Elevation._is_path(ways[id]) or !is_on_ground(ways[id].tags):
			continue
		for index in graph.samples[id].indexes:
			if on_road.has(index):
				continue
			var p = graph.points[index]
			var best = 0.0
			var height = 0.0
			for road in roads.get(Vector2i((p/cell).floor()), [ ]):
				var from = graph.points[road[0]]
				var along = graph.points[road[1]]-from
				var t = clampf((p-from).dot(along)/maxf(along.length_squared(), 0.0001), 0.0, 1.0)
				var share = 1.0-smoothstep(road[2]+1.5*scale, road[2]+PATH_REACH*scale, p.distance_to(from+t*along))
				if share > best:
					best = share
					height = lerpf(heights[road[0]], heights[road[1]], t)
			if best > 0.0 and absf(height-heights[index]) < MAX_PATH_STEP:
				heights[index] = lerpf(heights[index], height, best)

# Every height ends up between its own target and its neighbors, and long lengths count the neighbors more
static func _smooth(graph, targets: PackedFloat32Array, lengths: PackedFloat32Array, factor: float, weight_of: Callable, pairs: Array = [ ]) -> PackedFloat32Array:
	var weights = { }
	var totals = { }
	var sums = { }
	for index in range(targets.size()):
		var own = weight_of.call(index)
		var total = own
		var row = { }
		for i in range(graph.to[index].size()):
			var other = graph.to[index][i]
			if other == index:
				continue
			var length = factor*min(lengths[index], lengths[other])
			var weight = length*length/(STEP*STEP)*min(STEP/max(graph.cost[index][i], 0.1), 10.0)
			total += weight
			row[other] = row.get(other, 0.0)+weight
		weights[index] = row
		totals[index] = total
		sums[index] = own*targets[index]
	for pair in pairs:
		var weight = 10.0*max(1.0, pow(factor*min(lengths[pair[0]], lengths[pair[1]])/STEP, 2.0))
		for i in range(2):
			totals[pair[i]] += weight
			weights[pair[i]][pair[1-i]] = weights[pair[i]].get(pair[1-i], 0.0)+weight
	var solved = Elevation._balance(weights, totals, sums)
	var result = targets.duplicate()
	for index in solved:
		result[index] = solved[index]
	return result

# Returns the segments of all roads and tracks with their height at both ends, for the ground in the given area. Everything is in units
static func strips(ways: Dictionary, nodes: Dictionary, cells: Dictionary, profiles: Dictionary, scale: float, area: Rect2) -> Array:
	var result = [ ]
	for id in profiles:
		var way = ways[id]
		var tags = way.tags
		if tags.get("tunnel", "no") == "yes" and !Elevation.is_bridge(tags):
			continue
		# Many tracks on a viaduct only have a layer, and the ground below them belongs to the streets
		var is_viaduct = is_track(tags) and Elevation._layer(tags) > 0
		var reach = 0.5*TRACK_WIDTH*scale
		if !is_track(tags):
			var bounds = RoadNetwork.lane_bounds(Lanes.parse(tags, false), tags, scale, false)
			reach = max(-bounds[0], bounds[-1])
		if !Elevation._box(way, nodes).grow(reach).intersects(area, true):
			continue
		var line = _simplify(way, nodes, profiles[id])
		for i in range(line.size()-1):
			if Rect2(line[i].point, Vector2.ZERO).expand(line[i+1].point).grow(reach).intersects(area, true):
				result.append({ from = line[i].point, to = line[i+1].point, from_height = scale*line[i].height, to_height = scale*line[i+1].height, reach = reach, is_bridge = !is_on_ground(tags) or is_viaduct, is_rail_bridge = is_track(tags) and (!is_on_ground(tags) or is_viaduct), cells = cells.get(id, 1),
					clearance = scale*(BELOW_CURBLESS if tags.get("highway", "") in CURBLESS else BELOW_ROAD) })
	return result

# Turns every road into a surface of its own just above the ground, which stays smooth where the ground has bends
static func add_supports(elevations: Dictionary, ways: Dictionary, nodes: Dictionary, profiles: Dictionary, size: float, scale: float, terrain):
	var area = Rect2(Vector2.ZERO, size*Vector2.ONE).grow(MARGIN*scale)
	for id in profiles:
		var way = ways[id]
		var is_rail = is_track(way.tags)
		if !Elevation._box(way, nodes).intersects(area, true):
			continue
		var known = elevations.get(id)
		var profile = profiles[id]
		if known != null and (known.is_bridge or !is_on_ground(way.tags)):
			continue
		var result = { distances = PackedFloat32Array(), heights = PackedFloat32Array(), grounds = PackedFloat32Array(), supports = PackedFloat32Array(), is_bridge = false, is_dug = known != null and Array(known.heights).min() < -MAX_SINK }
		var distance = 0.0
		var is_needed = !is_rail
		for i in range(way.refs.size()):
			var is_last = i == way.refs.size()-1
			var from = nodes[way.refs[i]]
			var to = from if is_last else nodes[way.refs[i+1]]
			var length = from.distance_to(to)
			var count = 1 if is_last else max(1, ceili(length/(STATION*scale)))
			for j in range(count):
				var at = distance+length*j/count
				var ground = terrain.drawn_at(from.lerp(to, float(j)/count))/scale
				result.distances.append(at)
				var height = smooth_height_at(profile, at)-ground
				if is_rail and known != null:
					# Raised tracks already know their height above the sea, which is level in stations
					result.heights.append(max(0.0, Elevation.height_at(known, at)+Elevation.height_at(known, at, "grounds")-ground))
					result.grounds.append(ground)
					result.supports.append(1.0)
					is_needed = true
					continue
				if is_rail:
					is_needed = is_needed or height > RAIL_GAPS[1]
					height *= smoothstep(RAIL_GAPS[0], RAIL_GAPS[1], height)
				result.heights.append(height+(Elevation.height_at(known, at) if known != null else 0.0))
				result.grounds.append(ground)
				result.supports.append(1.0)
			distance += length
		if is_needed:
			elevations[id] = result

# Returns the height between two samples on a curve without bends
static func smooth_height_at(profile: Dictionary, distance: float) -> float:
	var d = profile.distances
	var h = profile.heights
	var i = clampi(d.bsearch(distance)-1, 0, d.size()-2)
	var length = d[i+1]-d[i]
	if length < 0.001:
		return h[i]
	var from = (h[i+1]-h[i-1])/max(d[i+1]-d[i-1], 0.001) if i > 0 else (h[i+1]-h[i])/length
	var to = (h[i+2]-h[i])/max(d[i+2]-d[i], 0.001) if i < d.size()-2 else (h[i+1]-h[i])/length
	var t = clampf((distance-d[i])/length, 0.0, 1.0)
	return h[i]*(1+2*t)*(1-t)*(1-t)+h[i+1]*t*t*(3-2*t)+length*(from*t*(1-t)*(1-t)-to*t*t*(1-t))

# Joins the bends of a way and the samples of its height into one line without needless points
static func _simplify(way, nodes, profile) -> Array:
	var all = [ ]
	var distance = 0.0
	var next = 0
	for i in range(way.refs.size()):
		var point = nodes[way.refs[i]]
		if i > 0:
			var before = nodes[way.refs[i-1]]
			var length = before.distance_to(point)
			while next < profile.distances.size() and profile.distances[next] < distance+length-0.01:
				if profile.distances[next] > distance+0.01:
					all.append({ point = before.lerp(point, (profile.distances[next]-distance)/length), height = profile.heights[next], distance = profile.distances[next], is_bend = false })
				next += 1
			distance += length
		all.append({ point = point, height = Elevation.height_at(profile, distance), distance = distance, is_bend = true })
	var result = [ all[0] ]
	var skipped = [ ]
	for i in range(1, all.size()):
		var last = result[-1]
		if !skipped.is_empty() and (skipped[-1].is_bend or skipped.any(func(other): return abs(lerpf(last.height, all[i].height, (other.distance-last.distance)/max(all[i].distance-last.distance, 0.01))-other.height) > TOLERANCE)):
			result.append(skipped[-1])
			skipped.clear()
		skipped.append(all[i])
	result.append(all[-1])
	return result
