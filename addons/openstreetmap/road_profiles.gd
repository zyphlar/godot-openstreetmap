extends RefCounted

# Works out how high roads and tracks run through the hills, in meters above the sea. The ground gets filled or cut to match them, and bridges and tunnels go straight from one end to the other
# terrain.gd uses the result to shape the ground, and elevation.gd adds the ramps that bridges need on top

const Elevation = preload("res://addons/openstreetmap/elevation.gd")
const RoadNetwork = preload("res://addons/openstreetmap/road_network.gd")
const Lanes = preload("res://addons/openstreetmap/thirdparty/osm2lanes/lanes.gd")

# Heights are sampled this often along a road, in meters
const STEP = 10.0
# Hills shorter than this get leveled, in meters. Larger numbers make a road smoother and its banks higher
const LENGTHS = { "motorway": 130.0, "trunk": 110.0, "primary": 80.0, "secondary": 65.0, "tertiary": 50.0, "service": 20.0 }
const OTHER_LENGTH = 35.0
const TRACK_LENGTH = 150.0
# The second round only takes the edge off the ends of bridges and tunnels
const SECOND_ROUND = 0.5
# How much the ground counts at the end of a bridge, where the pictures often show the valley already, and on the bridge itself
const END_WEIGHT = 0.15
const SPAN_WEIGHT = 0.0002
# Samples that lie this close to a straight line are left out, in meters
const TOLERANCE = 0.03
const TRACK_WIDTH = 3.4
# Roads that hang over the ground by more than this at an edge stand on walls, in meters
const MAX_GAP = 0.6
const MIN_GAP = 0.1
const GAP_STEP = 5.0
const MAX_COVER = 0.3
# Neighboring tiles have to find the same walls this far beyond their border
const GAP_MARGIN = 60.0

static func is_track(tags: Dictionary) -> bool:
	return tags.get("railway", "") in Elevation.RAILWAYS and !tags.has("highway")

static func has_profile(way: Dictionary) -> bool:
	var tags = way.tags
	if way.refs.size() < 2 or tags.get("area", "no") == "yes" or tags.get("indoor", "no") == "yes":
		return false
	if is_track(tags):
		return tags.get("tunnel", "no") in [ "no", "" ]
	return tags.has("highway") and !(tags.highway in RoadNetwork.HIDDEN+RoadNetwork.PATHS)

# Tells whether a way carries its own ground
static func is_on_ground(tags: Dictionary) -> bool:
	return !Elevation.is_bridge(tags) and !Elevation.is_rail_bridge(tags) and tags.get("tunnel", "no") != "yes"

static func _length_of(tags: Dictionary) -> float:
	if is_track(tags):
		return TRACK_LENGTH
	return LENGTHS.get(tags.highway.trim_suffix("_link"), OTHER_LENGTH)*(0.6 if tags.highway.ends_with("_link") else 1.0)

# Returns the profiles of a tile by way id, and those of its four corners. Tiles that share a corner get the same result there, and each tile blends its corners
static func build(ways: Dictionary, nodes: Dictionary, cells: Dictionary, size: float, scale: float, place: Vector2i, natural_at: Callable) -> Dictionary:
	var own = { }
	for id in ways:
		if has_profile(ways[id]):
			own[id] = ways[id]
	var corners = [ ]
	for corner in Elevation.CORNERS:
		var known = Elevation.ways_at_corner(own, cells, corner)
		corners.append(Elevation.solve_once([ "roads", place+corner, hash(known.keys()) ], _solve.bind(known, nodes, scale, natural_at)))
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
	var meetings = Elevation._find_meetings(graph, ways, scale)
	Elevation._link_merging_roads(graph, meetings, scale)
	Elevation._level_intersections(graph, meetings, scale)
	graph.samples = all
	var heights = PackedFloat32Array()
	for index in range(count):
		heights.append(natural_at.call(graph.points[index])/scale)
	heights = _smooth(graph, heights, lengths, 1.0, func(index): return SPAN_WEIGHT if is_free[index] else END_WEIGHT if is_up[index] else 1.0)
	heights = _smooth(graph, heights, lengths, SECOND_ROUND, func(_index): return 1.0)
	var result = { }
	for id in graph.samples:
		var samples = graph.samples[id]
		result[id] = { distances = samples.distances, heights = PackedFloat32Array(Array(samples.indexes).map(func(index): return heights[index])) }
	return result

# Every height ends up between its own target and its neighbors, and long lengths count the neighbors more
static func _smooth(graph, targets: PackedFloat32Array, lengths: PackedFloat32Array, factor: float, weight_of: Callable) -> PackedFloat32Array:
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
		var reach = 0.5*TRACK_WIDTH*scale
		if !is_track(tags):
			var bounds = RoadNetwork.lane_bounds(Lanes.parse(tags, false), tags, scale, false)
			reach = max(-bounds[0], bounds[-1])
		if !Elevation._box(way, nodes).grow(reach).intersects(area, true):
			continue
		var line = _simplify(way, nodes, profiles[id])
		for i in range(line.size()-1):
			if Rect2(line[i].point, Vector2.ZERO).expand(line[i+1].point).grow(reach).intersects(area, true):
				result.append({ from = line[i].point, to = line[i+1].point, from_height = scale*line[i].height, to_height = scale*line[i+1].height, reach = reach, is_bridge = !is_on_ground(tags), cells = cells.get(id, 1) })
	return result

# Finds the roads that can't lie on the ground because a lower one beside them needs it, and adds them to the elevations as level roads on walls
static func add_supports(elevations: Dictionary, ways: Dictionary, nodes: Dictionary, profiles: Dictionary, size: float, scale: float, terrain):
	var area = Rect2(Vector2.ZERO, size*Vector2.ONE).grow(GAP_MARGIN*scale)
	var roads = { }
	var by_ref = { }
	var queue = [ ]
	for id in profiles:
		var way = ways[id]
		if !is_on_ground(way.tags) or is_track(way.tags):
			continue
		var bounds = RoadNetwork.lane_bounds(Lanes.parse(way.tags, false), way.tags, scale, false)
		if !Elevation._box(way, nodes).grow(max(-bounds[0], bounds[-1])).intersects(area, true):
			continue
		var road = { samples = [ ], refs = { } }
		roads[id] = road
		var distance = 0.0
		for i in range(way.refs.size()):
			var from = nodes[way.refs[i]]
			var is_last = i == way.refs.size()-1
			var to = nodes[way.refs[i-1 if is_last else i+1]]
			var length = from.distance_to(to)
			var side = Vector2(from.y-to.y, to.x-from.x)/max(length, 0.001)*(-1 if is_last else 1)
			road.refs[way.refs[i]] = road.samples.size()
			by_ref.get_or_add(way.refs[i], [ ]).append(id)
			var count = 1 if is_last else max(1, ceili(length/(GAP_STEP*scale)))
			for j in range(count):
				var sample = { distance = distance+(0.0 if is_last else length*j/count), ref = way.refs[i] if j == 0 else null, is_hanging = false }
				var p = from.lerp(to, 0.0 if is_last else float(j)/count)
				sample.rise = Elevation.height_at(elevations[id], sample.distance) if elevations.has(id) else 0.0
				sample.top = Elevation.height_at(profiles[id], sample.distance)
				sample.middle = terrain.drawn_at(p)/scale
				var edges = [ sample.middle, terrain.drawn_at(p+bounds[0]*side)/scale, terrain.drawn_at(p+bounds[-1]*side)/scale ]
				sample.gap = sample.top+sample.rise-edges.min() if sample.rise > -0.01 else 0.0
				sample.cover = edges.max()-sample.top-sample.rise
				if sample.gap > MAX_GAP:
					queue.append([ id, road.samples.size() ])
				road.samples.append(sample)
			distance += length
	# Walls end one step after the road is back on the ground, also on the next roads
	while !queue.is_empty():
		var place = queue.pop_back()
		var road = roads[place[0]]
		if place[1] < 0 or place[1] >= road.samples.size():
			continue
		var sample = road.samples[place[1]]
		if sample.is_hanging:
			continue
		sample.is_hanging = true
		if sample.gap > MIN_GAP:
			queue.append([ place[0], place[1]-1 ])
			queue.append([ place[0], place[1]+1 ])
		if sample.ref != null:
			for id in by_ref[sample.ref]:
				queue.append([ id, roads[id].refs[sample.ref] ])
	for id in roads:
		var samples = roads[id].samples
		if !samples.any(func(sample): return sample.is_hanging):
			continue
		var result = { distances = PackedFloat32Array(), heights = PackedFloat32Array(), grounds = PackedFloat32Array(), supports = PackedFloat32Array(), is_bridge = false }
		for sample in samples:
			# Higher ground beside a wall has to stay below the road
			var top = sample.top+sample.rise+(clamp(sample.cover+0.05, 0.05, MAX_COVER) if sample.is_hanging else 0.0)
			var height = top-sample.middle if sample.is_hanging else sample.rise
			result.distances.append(sample.distance)
			result.heights.append(height)
			result.grounds.append(top-height)
			result.supports.append(1.0 if sample.is_hanging else 0.0)
		elevations[id] = result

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
