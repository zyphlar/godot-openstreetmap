extends RefCounted

# Works out how high roads run on bridges and on the ramps that lead up to them, in meters above the ground

const Heights = preload("res://addons/openstreetmap/thirdparty/osm2world/heights.gd")
const Lanes = preload("res://addons/openstreetmap/thirdparty/osm2lanes/lanes.gd")
const RoadNetwork = preload("res://addons/openstreetmap/road_network.gd")

# These are in meters, and clearance is the free space below a bridge without a mapped height
const CLEARANCE = 5.0
const PATH_CLEARANCE = 3.0
const DECK = 0.8
# Ramps use the first slope and only get steeper when there's no room
const SLOPE = 0.06
const MAX_SLOPE = 0.15
const STEP = 4.0
const CREST = 12.0
const FOOT = 0.6
const APPROACH = 230.0
# Raise this to flatten the dips between two high points of a bridge even more
const DIP_ROUNDS = 40
const SMOOTH_ROUNDS = 8
# Lower parts of a ramp keep their slope and reach the ground
const HIGH = 2.0
const REACH = 370.0
# Stairs climb this much faster than roads
const STAIRS = 10.0

const RAILWAYS = [ "rail", "light_rail", "tram", "narrow_gauge", "subway", "monorail" ]

static func is_bridge(tags: Dictionary) -> bool:
	return tags.get("highway", "") != "" and !(tags.highway in RoadNetwork.HIDDEN) and !(tags.get("bridge", "no") in [ "no", "" ]) and tags.get("tunnel", "no") != "yes" and tags.get("indoor", "no") != "yes" and tags.get("area", "no") != "yes"

static func _layer(tags) -> int:
	var layer = int(tags.get("layer", "0"))
	return clampi(max(layer, 1), 1, 5) if is_bridge(tags) else layer

# Neighbor tiles have to agree about heights, so a tile also needs the maps of these neighbors
static func neighbors_with_bridges(ways: Dictionary, nodes: Dictionary, rect: Rect2, scale: float) -> Array:
	var tiles = { }
	var area = rect.grow(REACH*scale)
	for way in ways.values():
		if is_bridge(way.tags):
			for ref in way.refs:
				if area.has_point(nodes[ref]):
					var tile = RoadNetwork._tile_of(nodes[ref], rect.size.x)
					if tile != Vector2i.ZERO and abs(tile.x) < 2 and abs(tile.y) < 2:
						tiles[tile] = true
	return tiles.keys()

# Returns distances and heights along every way that leaves the ground, by way id
static func build(ways: Dictionary, nodes: Dictionary, tile_size: float, scale: float) -> Dictionary:
	var bridges = ways.values().filter(func(way): return is_bridge(way.tags) and way.refs.size() > 1)
	if bridges.is_empty():
		return { }
	var bounds = { }
	for way in ways.values():
		if (way.tags.has("highway") or way.tags.get("railway", "") in RAILWAYS) and way.refs.size() > 1 and !(way.tags.get("highway", "") in RoadNetwork.HIDDEN) and way.tags.get("tunnel", "no") in [ "no", "" ] and way.tags.get("indoor", "no") != "yes":
			var box = Rect2(nodes[way.refs[0]], Vector2.ZERO)
			for ref in way.refs:
				box = box.expand(nodes[ref])
			bounds[way.id] = box
	var graph = { points = PackedVector2Array(), edges = [ ], ids = { }, samples = { }, tile_size = tile_size }
	for way in bridges:
		_add_to_graph(graph, way, nodes, scale, true)
	for id in bounds:
		var way = ways[id]
		if way.tags.has("highway") and way.tags.get("area", "no") != "yes" and !graph.samples.has(id) and bridges.any(func(bridge): return bounds.has(bridge.id) and bounds[bridge.id].grow(APPROACH*scale).intersects(bounds[id])):
			_add_to_graph(graph, way, nodes, scale, false)
	_link_merging_roads(graph, ways, scale)
	var levels = _bridge_levels(graph, bridges, scale)
	var ramps = PackedFloat32Array()
	ramps.resize(graph.points.size())
	var crossings = _crossings(graph, bridges, ways, bounds, nodes, scale)
	for index in crossings:
		_add_ramp(graph, ramps, index, crossings[index], scale, false)
	for index in levels:
		levels[index] = max(levels[index], ramps[index])
	_fill_dips(graph, levels, ramps)
	# Stairs and paths that leave a bridge halfway still have to come down
	for index in levels:
		if levels[index] > ramps[index]+0.05 and graph.edges[index].any(func(edge): return !edge.is_bridge):
			_add_ramp(graph, ramps, index, levels[index], scale, true)
	var result = { }
	for id in graph.samples:
		var samples = graph.samples[id]
		var heights = PackedFloat32Array()
		var is_raised = false
		for index in samples.indexes:
			var height = levels.get(index, ramps[index]) if samples.is_bridge else ramps[index]
			# Eases into the slope at the bottom of a ramp
			height = height*height/(2.0*FOOT) if height < FOOT else height-0.5*FOOT
			heights.append(height)
			is_raised = is_raised or height > 0.02
		if is_raised:
			result[id] = { distances = samples.distances, heights = heights, is_bridge = samples.is_bridge }
	return result

static func _add_node(graph, point) -> int:
	graph.points.append(point)
	graph.edges.append([ ])
	return graph.points.size()-1

static func _add_to_graph(graph, way, nodes, scale, bridge):
	var indexes = PackedInt32Array()
	var distances = PackedFloat32Array()
	var factor = STAIRS if way.tags.get("highway", "") == "steps" else 1.0
	var distance = 0.0
	for i in range(way.refs.size()):
		var ref = way.refs[i]
		if !graph.ids.has(ref):
			graph.ids[ref] = _add_node(graph, nodes[ref])
		if i > 0:
			var from = nodes[way.refs[i-1]]
			var length = from.distance_to(nodes[ref])
			var count = max(1, ceili(length/(STEP*scale)))
			for j in range(1, count+1):
				var index = graph.ids[ref] if j == count else _add_node(graph, from.lerp(nodes[ref], float(j)/count))
				var cost = factor*length/count
				graph.edges[index].append({ to = indexes[-1], cost = cost, is_bridge = bridge })
				graph.edges[indexes[-1]].append({ to = index, cost = cost, is_bridge = bridge })
				distances.append(distance+length*j/count)
				indexes.append(index)
			distance += length
		else:
			indexes.append(graph.ids[ref])
			distances.append(0.0)
	graph.samples[way.id] = { ends = [ way.refs[0], way.refs[-1] ], indexes = indexes, distances = distances, is_bridge = bridge }

# Keeps roads that split or merge at the same height for as long as they overlap
static func _link_merging_roads(graph, ways, scale):
	var meetings = { }
	for id in graph.samples:
		if ways[id].tags.highway in RoadNetwork.PATHS:
			continue
		var edges = RoadNetwork.lane_bounds(Lanes.parse(ways[id].tags, false), ways[id].tags, scale, false)
		var samples = graph.samples[id]
		for i in range(2):
			var ref = samples.ends[i]
			if !meetings.has(ref):
				meetings[ref] = [ ]
			var indexes = samples.indexes.duplicate()
			if i == 1:
				indexes.reverse()
			meetings[ref].append({ indexes = indexes, half_width = max(-edges[0], edges[-1]), is_bridge = samples.is_bridge })
	for roads in meetings.values():
		for i in range(roads.size()):
			for j in range(i):
				var a = roads[i]
				var b = roads[j]
				if a.is_bridge != b.is_bridge:
					continue
				var closest = 0
				for index in a.indexes.slice(1):
					var point = graph.points[index]
					while closest < b.indexes.size()-1 and point.distance_squared_to(graph.points[b.indexes[closest+1]]) < point.distance_squared_to(graph.points[b.indexes[closest]]):
						closest += 1
					if closest == 0 or point.distance_to(graph.points[b.indexes[closest]]) > a.half_width+b.half_width+scale:
						break
					graph.edges[index].append({ to = b.indexes[closest], cost = 0.0, is_bridge = a.is_bridge, is_link = true })
					graph.edges[b.indexes[closest]].append({ to = index, cost = 0.0, is_bridge = a.is_bridge, is_link = true })

# Bridges rise from their ends to the height of their layer
static func _bridge_levels(graph, bridges, scale) -> Dictionary:
	var levels = { }
	for way in bridges:
		var height = _layer(way.tags)*(CLEARANCE+DECK)
		for key in [ "height", "bridge:height" ]:
			var mapped = Heights.parse_length(way.tags.get(key, ""))
			if mapped > 0:
				height = mapped
		for index in graph.samples[way.id].indexes:
			levels[index] = min(levels.get(index, INF), height+0.5*FOOT)
	var queue = [ ]
	for way in bridges:
		for index in [ graph.samples[way.id].indexes[0], graph.samples[way.id].indexes[-1] ]:
			var edges = graph.edges[index]
			# Bridges that end without a road lead into a building and stay up
			if edges.any(func(edge): return !edge.is_bridge) and edges.filter(func(edge): return edge.is_bridge and !edge.has("is_link")).size() == 1:
				levels[index] = 0.0
	queue = levels.keys()
	while !queue.is_empty():
		var next = { }
		for index in queue:
			for edge in graph.edges[index]:
				if edge.is_bridge:
					var level = levels[index]+SLOPE*edge.cost/scale
					if level < levels[edge.to]-0.001:
						levels[edge.to] = level
						next[edge.to] = true
		queue = next.keys()
	return levels

# Roads run level from one high point to the next, and only their ends lead down
static func _fill_dips(graph, levels, ramps):
	var heights = { }
	for index in range(ramps.size()):
		if levels.has(index) or ramps[index] > HIGH:
			heights[index] = max(levels.get(index, 0.0), ramps[index])
	var neighbors = { }
	for index in heights:
		var bridges = graph.edges[index].filter(func(edge): return edge.is_bridge)
		# Bridges end where only one part of them goes on
		var is_end = levels.has(index) and bridges.filter(func(edge): return !edge.has("is_link")).size() < 2
		var edges = bridges if levels.has(index) else graph.edges[index]
		if !is_end and edges.size() > 1 and edges.all(func(edge): return heights.has(edge.to)):
			neighbors[index] = edges.map(func(edge): return edge.to)
	for round in range(DIP_ROUNDS+SMOOTH_ROUNDS):
		var smooth = { }
		for index in neighbors:
			var sum = 0.0
			for other in neighbors[index]:
				sum += heights[other]
			var height = 0.5*(heights[index]+sum/neighbors[index].size())
			# The first rounds only raise dips, and the last ones round off the peaks too
			if round >= DIP_ROUNDS or height > heights[index]:
				smooth[index] = height
		heights.merge(smooth, true)
	for index in neighbors:
		if levels.has(index):
			levels[index] = heights[index]
		else:
			ramps[index] = heights[index]

# Finds the points where bridges cross something, with the height they need there
static func _crossings(graph, bridges, ways, bounds, nodes, scale) -> Dictionary:
	var result = { }
	for bridge in bridges:
		var layer = _layer(bridge.tags)
		var samples = graph.samples[bridge.id]
		for id in bounds:
			var other = ways[id]
			if id == bridge.id or !bounds.has(bridge.id) or !bounds[id].intersects(bounds[bridge.id], true) or _layer(other.tags) >= layer:
				continue
			var clearance = PATH_CLEARANCE if other.tags.get("highway", "") in RoadNetwork.PATHS else CLEARANCE
			for key in [ "maxheight", "maxheight:physical" ]:
				var mapped = Heights.parse_length(other.tags.get(key, ""))
				if mapped > 0:
					clearance = mapped+0.2
			var height = clearance+DECK+0.5*FOOT
			if is_bridge(other.tags):
				height += _layer(other.tags)*(CLEARANCE+DECK)
			var distance = 0.0
			for i in range(bridge.refs.size()-1):
				var a = nodes[bridge.refs[i]]
				var b = nodes[bridge.refs[i+1]]
				if !bounds[id].intersects(Rect2(a, Vector2.ZERO).expand(b), true):
					distance += a.distance_to(b)
					continue
				for j in range(other.refs.size()-1):
					if other.refs[j] in [ bridge.refs[i], bridge.refs[i+1] ] or other.refs[j+1] in [ bridge.refs[i], bridge.refs[i+1] ]:
						continue
					var point = Geometry2D.segment_intersects_segment(a, b, nodes[other.refs[j]], nodes[other.refs[j+1]])
					if point != null:
						var sample = clampi(samples.distances.bsearch(distance+a.distance_to(point)), 0, samples.indexes.size()-1)
						result[samples.indexes[sample]] = max(result.get(samples.indexes[sample], 0.0), height)
				distance += a.distance_to(b)
	return result

# Lowers the road on all sides of a high point, and reaches the ground before a ramp leaves its tile
static func _add_ramp(graph, ramps, start, height, scale, is_exit):
	var limit = (height/SLOPE+CREST)*scale
	var distances = { start: 0.0 }
	var room = INF
	var queue = [ start ]
	while !queue.is_empty():
		var next = { }
		for index in queue:
			for edge in graph.edges[index]:
				if is_exit and edge.is_bridge:
					continue
				var distance = distances[index]+edge.cost
				if !edge.is_bridge and RoadNetwork._tile_of(graph.points[index], graph.tile_size) != RoadNetwork._tile_of(graph.points[edge.to], graph.tile_size):
					room = min(room, distances[index])
					continue
				if distance < limit and distance < distances.get(edge.to, INF)-0.001:
					distances[edge.to] = distance
					next[edge.to] = true
		queue = next.keys()
	var crest = 0.0 if is_exit else CREST
	var slope = max(SLOPE, height/max(room/scale-0.5*crest, 0.1))
	if !is_exit and slope > MAX_SLOPE:
		slope = MAX_SLOPE
		height = max(0.0, slope*(room/scale-0.5*crest))
	for index in distances:
		var distance = distances[index]/scale
		var drop = slope*distance*distance/(2.0*crest) if distance < crest else slope*(distance-0.5*crest)
		ramps[index] = max(ramps[index], height-drop)

# Returns the height at a distance along a profile from build
static func height_at(profile: Dictionary, distance: float) -> float:
	var i = clampi(profile.distances.bsearch(distance)-1, 0, profile.distances.size()-2)
	var t = clamp(inverse_lerp(profile.distances[i], profile.distances[i+1], distance), 0.0, 1.0)
	return lerp(profile.heights[i], profile.heights[i+1], t)
