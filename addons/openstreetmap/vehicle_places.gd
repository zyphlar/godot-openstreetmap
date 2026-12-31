extends RefCounted

# Lists where trains stand that players can use. Every place has a kind, a position, a direction and an id that all tiles agree on

const Network = preload("res://addons/openstreetmap/road_network.gd")

# One of this many tracks gets a train, by the kind of its service
const TRACK_SHARES = { "siding": 2, "spur": 2, "yard": 5 }
const MAX_TRAINS = 2
# Shorter tracks stay empty, in meters
const MIN_TRACK = { "rail": 70.0, "light_rail": 45.0, "tram": 45.0, "subway": 45.0 }
# Trains fill this part of their track at most
const TRACK_PART = 0.8
# Trains leave this much room at switches and roads, and stand on parts of a track that are longer than the last one, in meters
const SWITCH_ROOM = 28.0
const ROAD_ROOM = 14.0
const SHORTEST = 25.0

static func build(network: Dictionary, rect: Rect2, scale: float) -> Array:
	var result = [ ]
	_add_trains(result, network.tracks, rect, scale)
	return result

# Other tracks stay free for trains on their way
static func may_have_train(track) -> bool:
	return !track.is_main and TRACK_SHARES.has(track.service) and hash(track.way)%TRACK_SHARES[track.service] == 0

# The tile with the middle of the free part of a track has its train
static func _add_trains(result: Array, tracks: Array, rect: Rect2, scale: float):
	var candidates = tracks.filter(func(track): return may_have_train(track) and MIN_TRACK.has(track.kind) and !track.is_bridge and track.length > MIN_TRACK[track.kind]*scale)
	var places = candidates.map(func(track): return [ track, _free_part(track, scale) ])
	places = places.filter(func(place): return place[1].y-place[1].x > SHORTEST*scale and rect.has_point(Network.point_at(place[0], 0.5*(place[1].x+place[1].y), 0.0)))
	places.sort_custom(func(a, b): return a[0].length > b[0].length)
	for place in places.slice(0, MAX_TRAINS):
		var track = place[0]
		var middle = 0.5*(place[1].x+place[1].y)
		var direction = (Network.point_at(track, middle+scale, 0.0)-Network.point_at(track, middle-scale, 0.0)).normalized()
		result.append({ kind = "train", position = Network.point_at(track, middle, 0.0), direction = direction, id = "train/way/%s" % track.way, track = track.kind, length = min(place[1].y-place[1].x, TRACK_PART*track.length) })

# Returns the longest part of a track away from switches and roads, where a train is in nobody's way
static func _free_part(track, scale: float) -> Vector2:
	var taken = track.nodes.map(func(node): return Vector2(node[0]-SWITCH_ROOM*scale, node[0]+SWITCH_ROOM*scale))
	taken.append_array(track.shared_nodes.map(func(node): return Vector2(node[0]-ROAD_ROOM*scale, node[0]+ROAD_ROOM*scale)))
	taken.append(Vector2(track.length, track.length))
	taken.sort()
	var best = Vector2.ZERO
	var from = 0.0
	for part in taken:
		if part.x-from > best.y-best.x:
			best = Vector2(from, part.x)
		from = max(from, part.y)
	return best
