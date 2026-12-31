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

static func build(network: Dictionary, rect: Rect2, scale: float) -> Array:
	var result = [ ]
	_add_trains(result, network.tracks, rect, scale)
	return result

# The tile with the middle of a track has its train
static func _add_trains(result: Array, tracks: Array, rect: Rect2, scale: float):
	var candidates = tracks.filter(func(track): return !track.is_main and TRACK_SHARES.has(track.service) and MIN_TRACK.has(track.kind) and hash(track.way)%TRACK_SHARES[track.service] == 0 and !track.is_bridge and track.length > MIN_TRACK[track.kind]*scale)
	candidates = candidates.filter(func(track): return rect.has_point(Network.point_at(track, 0.5*track.length, 0.0)))
	candidates.sort_custom(func(a, b): return a.length > b.length)
	for track in candidates.slice(0, MAX_TRAINS):
		var middle = 0.5*track.length
		var direction = (Network.point_at(track, middle+scale, 0.0)-Network.point_at(track, middle-scale, 0.0)).normalized()
		result.append({ kind = "train", position = Network.point_at(track, middle, 0.0), direction = direction, id = "train/way/%s" % track.way, track = track.kind, length = TRACK_PART*track.length })
