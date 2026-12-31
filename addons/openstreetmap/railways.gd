extends RefCounted

# Turns railways into pieces like those of roads, and finds the places where they cross a road

const Network = preload("res://addons/openstreetmap/road_network.gd")
const SignNames = preload("res://addons/openstreetmap/sign_names.gd")
const Platforms = preload("res://addons/openstreetmap/platforms.gd")
const Lanes = preload("res://addons/openstreetmap/thirdparty/osm2lanes/lanes.gd")

const DRAWN = [ "rail", "light_rail", "tram", "narrow_gauge", "subway", "monorail" ]
# Traffic lets trains of these kinds pass
const PASSENGER_KINDS = [ "light_rail", "tram", "subway", "monorail" ]
# Below paths in the order of levels in road_network.gd
const LEVEL = -1
# Trains only use these, and others are for freight yards and sidings
const MAIN_USES = [ "main", "branch", "" ]

# These are in meters
const WIDTH = 4.0
# How often to check whether tracks run on a road
const SAMPLE = 2.0
# Cars stop this far from the middle of a track
const STOP_DISTANCE = 4.6
const MAX_STOP_DISTANCE = 14.0
# Signs stay out of the way of trains at this part of the stop distance
const CLEARANCE = 0.55
# Tracks that are closer than this along a road share a crossing
const GROUP = 30.0
const SIGN_DISTANCE = 0.9
# Wheels touch the rails at this height
const RAIL_TOP = 0.16
const STREET_RAIL_TOP = 0.05
# Tracks that stay on roads for longer than this run along them
const STREET_LENGTH = 40.0
# Roads at a smaller angle than this (as a sine) only touch a track
const MIN_ANGLE = 0.25
const MAX_ARM = 11.0
const STATION_DISTANCE = 160.0
const TRUNK_DISTANCE = 2.4

# Lists the places where passenger trains stop with their names. Stations are often mapped beside the track, and stops on it
static func find_stops(map: Dictionary, scale: float) -> Array:
	var result = [ ]
	for id in map.node_tags:
		var tags = map.node_tags[id]
		if (_is_stop(tags) or tags.get("railway", "") in [ "station", "halt" ]) and map.nodes.has(id):
			result.append({ position = map.nodes[id], name = SignNames.name_of(tags), is_on_track = !(tags.get("railway", "") in [ "station", "halt" ]) })
	# Stops without a name belong to the closest station that has one
	var named = result.filter(func(stop): return stop.name != "")
	for stop in result:
		var nearest = STATION_DISTANCE*scale
		for other in named if stop.name == "" else [ ]:
			if other.position.distance_to(stop.position) < nearest:
				nearest = other.position.distance_to(stop.position)
				stop.name = other.name
	return result

# Returns the stations beyond the end and the start of a track as their longitude, latitude and name. Only the map server finds them, and missing ones are empty
static func _next_stations(tags: Dictionary) -> Array:
	return [ "next_station:forward", "next_station:backward" ].map(func(key):
		var parts = tags.get(key, "").split(" ", true, 2)
		if parts.size() < 3:
			return [ ]
		return [ parts[1].to_float(), parts[0].to_float(), SignNames.name_of({ "name": parts[2], "name:en": tags.get(key+":en", "") }) ])

static func _is_stop(tags: Dictionary) -> bool:
	return tags.get("railway", "") in [ "stop", "tram_stop" ] or (tags.get("public_transport", "") == "stop_position" and [ "train", "tram", "light_rail", "subway", "monorail" ].any(func(key): return tags.get(key, "") == "yes"))

# Large stations have sidings with platforms, and trains also need the sidings that lead there
static func _find_station_ways(ways: Array, node_tags: Dictionary) -> Dictionary:
	var sidings = ways.filter(func(way): return way.tags.get("service", "") in [ "siding", "crossover" ])
	var result = { }
	var reached = { }
	var found = sidings.filter(func(way): return way.refs.any(func(ref): return _is_stop(node_tags.get(ref, { }))))
	while !found.is_empty():
		for way in found:
			result[way.id] = true
			for ref in way.refs:
				reached[ref] = true
		found = sidings.filter(func(way): return !result.has(way.id) and way.refs.any(func(ref): return reached.has(ref)))
	return result

# Returns a piece for every track, with embedded set for the segments that lie on a road
static func make_pieces(ways: Array, nodes: Dictionary, elevations: Dictionary, road_pieces: Array, rect: Rect2, scale: float, terrain = null, node_tags: Dictionary = { }) -> Array:
	var pieces = [ ]
	var uses = { }
	var station_ways = _find_station_ways(ways, node_tags)
	var grid = Network._segment_grid(road_pieces, Network.CELL*scale) if !ways.is_empty() else { }
	for way in ways:
		if !(way.tags.get("tunnel", "no") in [ "no", "building_passage" ]) or way.tags.get("indoor", "no") == "yes" or Network.Elevation._layer(way.tags) <= Network.Elevation.DEEP_LAYER:
			continue
		var refs = [ ]
		for ref in way.refs:
			if refs.is_empty() or nodes[ref].distance_squared_to(nodes[refs[-1]]) > 0.0001:
				refs.append(ref)
		if refs.size() < 2:
			continue
		var tiles = Network.tiles_of(way, refs, nodes, rect.size.x)
		for ref in refs:
			uses[ref] = uses.get(ref, 0)+1
		var elevation = elevations.get(way.get("id", ""))
		var half = 0.5*WIDTH*scale
		var road = {
			is_foreign = way.get("is_foreign", false), tiles = tiles, level = LEVEL, crossing = "", elevation = elevation, is_raised = elevation != null, is_bridge = elevation != null and (elevation.is_bridge or Network.Elevation.is_rail_bridge(way.tags)), is_sunken = false,
			lanes = [ { type = "track", forward = true, width = WIDTH, turns = [ ] } ], bounds = PackedFloat32Array([ -half, half ]), kind = way.tags.railway, layer = 0, speed = _speed_of(way.tags),
			is_main = (way.tags.get("usage", "") in MAIN_USES and !way.tags.has("service") or station_ways.has(way.get("id", ""))) and (way.tags.railway == "rail" or way.tags.railway in PASSENGER_KINDS),
			service = way.tags.get("service", ""), number = Platforms.number_of({ "railway:track_ref": way.tags.get("railway:track_ref", "") }), next_stations = _next_stations(way.tags), way = way.get("id", ""),
		}
		var piece = Network._make_piece(road, refs, nodes, 0.0)
		piece.terrain = terrain
		piece.extra_stations = _road_borders(piece, grid, scale)
		Network._add_stations(piece, rect, scale)
		if piece.visible.has(1) or piece.is_raised:
			pieces.append(piece)
	var road_refs = { }
	for piece in road_pieces if !pieces.is_empty() else [ ]:
		for ref in piece.refs:
			road_refs[ref] = true
	for piece in pieces:
		piece.area = Network._area_of(piece)
		# Trains change to another track at these nodes
		for i in range(piece.refs.size()):
			if i == 0 or i == piece.refs.size()-1 or uses[piece.refs[i]] > 1:
				piece.nodes.append([ piece.distances[i], piece.refs[i] ])
		# Trains close the crossings at these nodes
		piece.shared_nodes = range(piece.refs.size()).filter(func(i): return road_refs.has(piece.refs[i])).map(func(i): return [ piece.distances[i], piece.refs[i] ])
		piece.embedded = PackedByteArray()
		for i in range(piece.s.size()-1):
			piece.embedded.append(1 if _is_on_road(0.5*(piece.positions[i]+piece.positions[i+1]), 0.5*(piece.heights[i]+piece.heights[i+1]), grid, scale) else 0)
	return pieces

# Returns the places of trees and other narrow things that leave room for trains
static func find_clear(tracks: Array, places: Array, scale: float) -> Array:
	if tracks.is_empty():
		return places
	var grid = Network._segment_grid(tracks, Network.CELL*scale)
	return places.filter(func(p): return !grid.get(Vector2i((p/(Network.CELL*scale)).floor()), [ ]).any(func(entry): return Geometry2D.get_closest_point_to_segment(p, entry[0].positions[entry[1]], entry[0].positions[entry[1]+1]).distance_to(p) < TRUNK_DISTANCE*scale))

static func _speed_of(tags) -> float:
	var limit = tags.get("maxspeed", "")
	var factor = 0.447 if limit.ends_with("mph") else 1.0/3.6
	limit = limit.trim_suffix("mph").strip_edges()
	return clamp(float(limit)*factor, 9.0, 20.0) if limit.is_valid_float() else 13.0

# Returns the distances where a track runs onto a road and off again
static func _road_borders(piece, grid, scale) -> Array:
	var result = [ ]
	var was_on = null
	for i in range(piece.points.size()-1):
		var from = piece.points[i]
		var to = piece.points[i+1]
		var steps = max(1, ceili(from.distance_to(to)/(SAMPLE*scale)))
		for j in range(steps):
			var s = lerp(piece.distances[i], piece.distances[i+1], (j+0.5)/steps)
			var height = Network.Elevation.height_at(piece.elevation, s)*scale if piece.is_raised else 0.0
			var is_on = _is_on_road(from.lerp(to, (j+0.5)/steps), height, grid, scale)
			if was_on != null and is_on != was_on:
				result.append(lerp(piece.distances[i], piece.distances[i+1], float(j)/steps))
			was_on = is_on
	return result

static func _is_on_road(point: Vector2, height: float, grid, scale) -> bool:
	for entry in grid.get(Vector2i((point/(Network.CELL*scale)).floor()), [ ]):
		var piece = entry[0]
		var i = entry[1]
		var along = piece.positions[i+1]-piece.positions[i]
		var t = (point-piece.positions[i]).dot(along)/max(along.length_squared(), 0.0001)
		if t < -0.02 or t > 1.02 or abs(lerp(piece.heights[i], piece.heights[i+1], t)-height) > 1.5*scale:
			continue
		var across = (point-piece.positions[i]).dot(Network._normal(along.normalized()))
		if across > piece.bounds[i][piece.roadway.x] and across < piece.bounds[i][piece.roadway.y]:
			return true
	return false

# Adds the signs and barriers of the crossings to the network, and the places where traffic waits to the roads
static func add_crossings(network, pieces: Array, rails: Array, node_tags: Dictionary, scale: float, drive_on_left: bool):
	var directions = { }
	var in_street = { }
	for rail in rails:
		for i in range(rail.refs.size()):
			directions[rail.refs[i]] = (rail.points[min(i+1, rail.points.size()-1)]-rail.points[max(i-1, 0)]).normalized()
			if _street_length(rail, rail.distances[i]) > STREET_LENGTH*scale:
				in_street[rail.refs[i]] = true
	if directions.is_empty():
		return
	for piece in pieces:
		var group = [ ]
		for i in range(piece.refs.size()):
			var ref = piece.refs[i]
			var tags = node_tags.get(ref, { })
			var is_equipped = [ "crossing:barrier", "crossing:light", "crossing:saltire" ].any(func(key): return tags.get(key, "no") != "no")
			if directions.has(ref) and (!in_street.has(ref) or is_equipped):
				var s = piece.distances[i]
				var angle = abs((piece.points[min(i+1, piece.points.size()-1)]-piece.points[max(i-1, 0)]).normalized().cross(directions[ref]))
				if angle < MIN_ANGLE:
					continue
				if !group.is_empty() and s-group[-1].s > GROUP*scale:
					_add_crossing(network, piece, group, scale, drive_on_left)
					group = [ ]
				group.append({ s = s, ref = ref, tags = tags, distance = min(STOP_DISTANCE/angle, MAX_STOP_DISTANCE)*scale })
		if !group.is_empty():
			_add_crossing(network, piece, group, scale, drive_on_left)

# Returns how far a track stays on roads around a place
static func _street_length(rail, s: float) -> float:
	var middle = clampi(rail.s.bsearch(s)-1, 0, rail.embedded.size()-1)
	if rail.embedded[middle] == 0 and middle+1 < rail.embedded.size():
		middle += 1
	return _run_length(rail, middle)

# Tells whether a segment of a track belongs to a long stretch on a road
static func is_in_street(rail, i: int, scale: float) -> bool:
	return _run_length(rail, i) > STREET_LENGTH*scale

static func _run_length(rail, middle: int) -> float:
	if rail.embedded[middle] == 0:
		return 0.0
	var first = middle
	while first > 0 and rail.embedded[first-1] == 1:
		first -= 1
	while middle+1 < rail.embedded.size() and rail.embedded[middle+1] == 1:
		middle += 1
	return rail.s[middle+1]-rail.s[first]

static func _add_crossing(network, piece, group: Array, scale, drive_on_left):
	var tags = { }
	for entry in group:
		tags.merge(entry.tags)
	# Trams share the street with everyone else
	if tags.get("railway", "") in [ "tram_level_crossing", "tram_crossing" ] and tags.get("crossing:barrier", "no") == "no" and tags.get("crossing:light", "no") == "no":
		return
	var refs = group.map(func(entry): return entry.ref)
	var barrier = tags.get("crossing:barrier", "no")
	var has_lights = tags.get("crossing:light", "no") != "no" or barrier != "no"
	var is_path = piece.level == Network.PATH
	var from = group[0].s-group[0].distance
	var to = group[-1].s+group[-1].distance
	if !is_path:
		piece.gaps.append(Vector2(from, to))
	for forward in [ true, false ]:
		var stop = from if forward else to
		var is_inside = stop > piece.start_cut and stop < piece.length-piece.end_cut
		stop = clamp(stop, min(piece.start_cut+0.3*scale, piece.length), max(piece.length-piece.end_cut-0.3*scale, 0.0))
		if is_path or Network._has_lane(piece, forward) or piece.lanes.any(func(lane): return lane.type == Lanes.SIDEWALK):
			piece.halts.append({ position = stop, forward = forward, kind = "railway", tracks = refs, length = to-from })
		if is_path or !Network._has_lane(piece, forward):
			continue
		if is_inside:
			piece.stops.append({ position = stop, forward = forward, dashed = false })
		if !Network.is_visible_at(piece, group[0].s):
			continue
		var one_way = !Network._has_lane(piece, !forward)
		var roadway = [ piece.base_bounds[piece.roadway.x], piece.base_bounds[piece.roadway.y] ]
		# Signs stand between the stop line and the tracks, on the side that traffic drives on
		var s = min(stop+1.6*scale, group[0].s-group[0].distance*CLEARANCE) if forward else max(stop-1.6*scale, group[-1].s+group[-1].distance*CLEARANCE)
		s = clamp(s, 0.1, piece.length-0.1)
		var direction = Network._direction_at(piece, s, forward)
		for is_near in [ true, false ] if barrier == "double_half" or one_way and barrier in [ "half", "yes" ] and roadway[1]-roadway[0] > MAX_ARM*scale else [ true ]:
			var is_left = (forward == drive_on_left) == is_near
			var edge = roadway[0]-SIGN_DISTANCE*scale if is_left else roadway[1]+SIGN_DISTANCE*scale
			var reach = 0.0
			if barrier != "no":
				var middle = 0.5*(roadway[0]+roadway[1])
				if !one_way and !is_path:
					middle = _middle_line(piece, middle)
				var end = middle if barrier != "full" and (!one_way or barrier == "double_half" or roadway[1]-roadway[0] > MAX_ARM*scale) else roadway[1] if is_left else roadway[0]
				reach = min(abs(end-edge), 1.4*MAX_ARM*scale)-0.3*scale
			# Arms point across the road from their post, and side is where that is for drivers
			network.signs.append({
				kind = "railway", position = Network.point_at(piece, s, edge), direction = direction, height = Network.height_at(piece, s, edge), reaches = [ ], tracks = refs,
				reach = reach/scale, side = 1.0 if is_left == forward else -1.0, has_lights = has_lights, count = group.size(), is_far = !is_near,
			})

# Returns the offset between the lanes of both directions
static func _middle_line(piece, fallback: float) -> float:
	for i in range(1, piece.lanes.size()):
		if Lanes.is_roadway(piece.lanes[i]) and Lanes.is_roadway(piece.lanes[i-1]) and piece.lanes[i].forward != piece.lanes[i-1].forward:
			return piece.base_bounds[i]
	return fallback
