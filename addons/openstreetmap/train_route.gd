extends RefCounted

# The way of a train over several tracks, in the space of the map. Add tracks to its end, and turn it around to add some to its start

const Lanes = preload("res://addons/openstreetmap/traffic_lanes.gd")

# Tracks that end this close to each other belong together, in scene units
const JOIN_DISTANCE = 1.2
# Trains only change to tracks whose direction differs by less than this, as a cosine
const MIN_COSINE = 0.9
# Tracks that turn by nearly the same angle are the same one, in radians
const SAME_TURN = 0.015

var points = PackedVector3Array()
var lengths = PackedFloat32Array()
# Distances and OSM nodes of the crossings
var nodes = [ ]
# Distances where the route goes on to another track
var joints = [ ]
var visited = { }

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
	visited[rail.id] = true

static func _reversed(list: Array) -> Array:
	var result = list.duplicate()
	result.reverse()
	return result

func reverse():
	var whole = length()
	points.reverse()
	lengths = Lanes.lengths_of(points)
	nodes = _reversed(nodes.map(func(node): return [ whole-node[0], node[1] ]))
	joints = _reversed(joints.map(func(joint): return whole-joint))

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
	points = points.slice(first)
	lengths = Lanes.lengths_of(points)
	nodes = nodes.filter(func(node): return node[0] >= start).map(func(node): return [ node[0]-start, node[1] ])
	joints = joints.filter(func(joint): return joint > start).map(func(joint): return joint-start)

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

# Follows the straightest tracks until the route is long enough or the loaded map ends. The callable can turn down tracks
func extend(tiles: Array, wanted_length: float, accepts = Callable()):
	while length() < wanted_length:
		var options = find_next(tiles, points[-1], (points[-1]-points[-2]).normalized())
		if accepts.is_valid():
			options = options.filter(func(option): return accepts.call(option.rail))
		if options.is_empty():
			return
		add(options[0].rail, options[0].origin, options[0].forward)
