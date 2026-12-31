extends RefCounted

# The way of a train over several tracks, in the space of the map. Add tracks to its end, and turn it around to add some to its start

const Lanes = preload("res://addons/openstreetmap/traffic_lanes.gd")

# Tracks that end this close to each other belong together, in scene units
const JOIN_DISTANCE = 1.2
# Trains only change to tracks whose direction differs by less than this, as a cosine
const MIN_COSINE = 0.9
# Tracks that turn by nearly the same angle are the same one, in radians
const SAME_TURN = 0.015
# Trains can't take a switch any more when it's closer than this
const SWITCH_ROOM = 6.0

# Places of trains are this far apart, in scene units
const SPACING = 3.0
# Trains whose tracks are closer than this to each other would touch, in meters
const TRAIN_ROOM = 2.6
# Tracks on another level than this don't matter, in scene units
const LEVEL_ROOM = 4.0

var points = PackedVector3Array()
var lengths = PackedFloat32Array()
# Distances and OSM nodes of the crossings
var nodes = [ ]
# Distances where the route goes on to another track
var joints = [ ]
var visited = { }
# Stations beyond the end and the start, as railways.gd returns them
var beyond = [ [ ], [ ] ]
# What trim_start left out, for trains that come back
var trimmed = null

func length() -> float:
	return lengths[-1]

# Pass the place of the tile that the track belongs to
func add(rail: Dictionary, origin: Vector3, forward: bool):
	var from = 0.0 if lengths.is_empty() else lengths[-1]
	if !points.is_empty():
		joints.append(from)
		from += points[-1].distance_to((rail.points[0] if forward else rail.points[-1])+origin)
	var count = rail.points.size()
	for i in range(count):
		var p = rail.points[i if forward else count-1-i]+origin
		if points.is_empty() or p.distance_to(points[-1]) > 0.01:
			lengths.append(0.0 if points.is_empty() else lengths[-1]+p.distance_to(points[-1]))
			points.append(p)
	for node in rail.nodes if forward else _reversed(rail.nodes):
		nodes.append([ from+(node[0] if forward else rail.lengths[-1]-node[0]), node[1] ])
	var next = rail.get("next_stations", [ [ ], [ ] ])
	if visited.is_empty():
		beyond[1] = next[1 if forward else 0]
	if !next[0 if forward else 1].is_empty():
		beyond[0] = next[0 if forward else 1]
	visited[rail.id] = true

static func _reversed(list: Array) -> Array:
	var result = list.duplicate()
	result.reverse()
	return result

func reverse():
	var whole = length()
	points.reverse()
	beyond = [ beyond[1], beyond[0] ]
	lengths = Lanes.lengths_of(points)
	nodes = _reversed(nodes.map(func(node): return [ whole-node[0], node[1] ]))
	joints = _reversed(joints.map(func(joint): return whole-joint))

func copy():
	var result = get_script().new()
	for key in [ "points", "lengths", "nodes", "joints", "visited", "beyond" ]:
		result.set(key, get(key).duplicate())
	result.trimmed = trimmed
	return result

# Lists places on the route as pairs of a position and the direction and speed of the train there
func list_places(from: float, to: float, speed: float = 0.0) -> Array:
	var result = [ ]
	var last = min(to, length())
	var at = max(from, 0.0)
	while at < last+SPACING:
		result.append([ place_at(min(at, last)), speed*direction_at(min(at, last)) ])
		at += SPACING
	return result

# Sorts the places of trains for find_train
static func make_grid(places: Array, scale: float) -> Dictionary:
	var room = TRAIN_ROOM*scale+SPACING
	var grid = { }
	for place in places:
		var cells = { }
		for corner in [ Vector2(-1, -1), Vector2(-1, 1), Vector2(1, -1), Vector2(1, 1) ]:
			cells[Vector2i(((Vector2(place[0].x, place[0].z)+room*corner)/(2.0*room)).floor())] = true
		for cell in cells:
			if !grid.has(cell):
				grid[cell] = [ ]
			grid[cell].append(place)
	return grid

# Returns the first distance between two places where a train is in the way, or INF. Pass true to skip trains that go in the same direction, and the second distance may be the smaller one
func find_train(from: float, to: float, grid: Dictionary, scale: float, is_only_oncoming: bool = false) -> float:
	if grid.is_empty():
		return INF
	var room = TRAIN_ROOM*scale
	var side = 1.0 if to > from else -1.0
	from = clamp(from, 0.0, length())
	to = clamp(to, 0.0, length())
	for i in range(floori(abs(to-from)/SPACING)+1):
		var at = from+side*SPACING*i
		var place = place_at(at)
		var near = grid.get(Vector2i((Vector2(place.x, place.z)/(2.0*(room+SPACING))).floor()))
		if near == null:
			continue
		var ahead = direction_at(at)
		for other in near:
			var way = other[0]-place
			if abs(way.y) < LEVEL_ROOM and abs(way.x*ahead.x+way.z*ahead.z) < 0.55*SPACING and abs(way.x*ahead.z-way.z*ahead.x) < room and !(is_only_oncoming and other[1].dot(ahead)*side > 1.0):
				return at
	return INF

# Takes another track at one of the switches after a distance that leads around the trains in the way. Returns false when there's none
func take_detour(tiles: Array, after: float, reach: float, wanted_length: float, grid: Dictionary, scale: float, accepts: Callable) -> bool:
	var blocked = find_train(after, after+reach, grid, scale, true)
	var switches = joints.filter(func(joint): return joint > after and joint < blocked)
	switches.reverse()
	for joint in switches:
		for option in find_next(tiles, place_at(joint), direction_at(joint-1.5)).filter(func(option): return !visited.has(option.rail.id) and accepts.call(option.rail)):
			var other = copy()
			other.cut(joint)
			other.add(option.rail, option.origin, option.forward)
			other.extend(tiles, wanted_length, func(rail): return accepts.call(rail) and !other.visited.has(rail.id))
			if other.find_train(after, after+reach, grid, scale, true) == INF and other.length() > min(blocked, joint+100.0):
				for key in [ "points", "lengths", "nodes", "joints", "visited", "beyond" ]:
					set(key, other.get(key))
				return true
	return false

# Keeps enough track before and behind a train that a player drives, and returns how much longer the start got
func look_ahead(tiles: Array, tail: float, head: float, view: float) -> float:
	extend(tiles, head+view)
	if tail > 0.5*view:
		return 0.0
	var added = restore_start()
	if added == 0.0:
		var old = length()
		reverse()
		extend(tiles, old+view)
		added = length()-old
		reverse()
	return added

# Takes the leftmost or rightmost track at the next switch that has one, and side is 1 for left. Returns how much longer the start got
func choose_track(tiles: Array, tail: float, head: float, is_back: bool, side: int, view: float) -> float:
	if !is_back:
		_turn_after(tiles, head, side, view)
		return 0.0
	var restored = restore_start()
	var rest = length()-tail-restored
	reverse()
	_turn_after(tiles, rest, -side, view)
	var added = length()-rest-tail
	reverse()
	return added

func _turn_after(tiles: Array, nose: float, side: int, view: float):
	for joint in joints:
		if joint < nose+SWITCH_ROOM:
			continue
		var options = find_next(tiles, place_at(joint), direction_at(joint-1.5))
		if options.size() < 2:
			continue
		options.sort_custom(func(a, b): return a.turn*side > b.turn*side)
		cut(joint)
		add(options[0].rail, options[0].origin, options[0].forward)
		extend(tiles, nose+view)
		return

# Forgets everything after a joint, and another track can follow there
func cut(distance: float):
	var count = lengths.bsearch(distance+0.001)
	points = points.slice(0, count)
	lengths = lengths.slice(0, count)
	nodes = nodes.filter(func(node): return node[0] <= distance)
	joints = joints.filter(func(joint): return joint < distance-0.01)

# Forgets the part before a distance
func trim_start(distance: float):
	var first = lengths.bsearch(distance)
	if first <= 0 or first > points.size()-2:
		return
	var start = lengths[first]
	trimmed = { points = points.slice(0, first), nodes = nodes.filter(func(node): return node[0] < start), joints = joints.filter(func(joint): return joint <= start), length = start }
	points = points.slice(first)
	lengths = Lanes.lengths_of(points)
	nodes = nodes.filter(func(node): return node[0] >= start).map(func(node): return [ node[0]-start, node[1] ])
	joints = joints.filter(func(joint): return joint > start).map(func(joint): return joint-start)

# Brings back the part before the start, and returns how much longer the route is
func restore_start() -> float:
	if trimmed == null:
		return 0.0
	var added = trimmed.length
	points = trimmed.points+points
	lengths = Lanes.lengths_of(points)
	nodes = trimmed.nodes+nodes.map(func(node): return [ node[0]+added, node[1] ])
	joints = trimmed.joints+joints.map(func(joint): return joint+added)
	trimmed = null
	return added

func place_at(distance: float) -> Vector3:
	return Lanes.place_at(points, lengths, clamp(distance, 0.0, length()))

func direction_at(distance: float) -> Vector3:
	return (place_at(distance+1.0)-place_at(distance-1.0)).normalized()

# Lists the tracks that go on from a place, each with its tile, its direction and how far it turns to the left in radians. The straightest comes first
static func find_next(tiles: Array, end: Vector3, ahead: Vector3) -> Array:
	var result = [ ]
	for tile in tiles:
		var local = end-tile.position
		if local.x < -5 or local.z < -5 or local.x > osm.TILE_SIZE+5 or local.z > osm.TILE_SIZE+5:
			continue
		var cell = Lanes.cell_of(local)
		for x in range(-1, 2):
			for y in range(-1, 2):
				for entry in tile.data.railways.ends.get(cell+Vector2i(x, y), [ ]):
					var rail = entry[0]
					var from = 0 if entry[1] else rail.points.size()-1
					if rail.points[from].distance_to(local) > JOIN_DISTANCE:
						continue
					# Switches start so gently that only a farther point tells where they lead
					var along = (Lanes.place_at(rail.points, rail.lengths, 12.0 if entry[1] else rail.lengths[-1]-12.0)-rail.points[from]).normalized()
					if along.dot(ahead) > MIN_COSINE:
						result.append({ rail = rail, origin = tile.position, forward = entry[1], turn = Vector2(ahead.x, ahead.z).angle_to(Vector2(along.x, along.z))*-1.0 })
	# Two tiles can both have a part of the same track, and only the longer part leads on
	result = result.filter(func(option): return !result.any(func(other): return abs(other.turn-option.turn) < SAME_TURN and other.rail.lengths[-1] > option.rail.lengths[-1]))
	result.sort_custom(func(a, b): return abs(a.turn) < abs(b.turn))
	return result

# Follows the straightest tracks until the route is long enough or the loaded map ends. The first callable can turn down tracks, and the second one picks from those when none is left
func extend(tiles: Array, wanted_length: float, accepts = Callable(), accepts_too = Callable()):
	while length() < wanted_length:
		var options = find_next(tiles, points[-1], (points[-1]-points[-2]).normalized())
		if accepts.is_valid():
			var liked = options.filter(func(option): return accepts.call(option.rail))
			options = liked if !liked.is_empty() or !accepts_too.is_valid() else options.filter(func(option): return accepts_too.call(option.rail))
		if options.is_empty():
			return
		add(options[0].rail, options[0].origin, options[0].forward)
