extends RefCounted

# Lists where bicycles and trains stand that players can use. Every place has a kind, a position, a direction and an id that all tiles agree on

const Network = preload("res://addons/openstreetmap/road_network.gd")

# One of this many bike racks gets a bicycle, up to a number for every tile
const RACK_SHARE = 5
const MAX_BICYCLES = 3
# One of this many tracks gets a train, by the kind of its service
const TRACK_SHARES = { "siding": 2, "spur": 2, "yard": 5 }
const MAX_TRAINS = 2
# Shorter tracks stay empty, in meters
const MIN_TRACK = { "rail": 70.0, "light_rail": 45.0, "tram": 45.0, "subway": 45.0 }
# Trains fill this part of their track at most
const TRACK_PART = 0.8

static func build(network: Dictionary, nodes: Dictionary, node_tags: Dictionary, ways: Dictionary, rect: Rect2, scale: float, buildings: Array) -> Array:
	var result = [ ]
	for id in node_tags:
		_add_bicycle(result, "node/%s" % id, node_tags[id], nodes[id], rect, buildings)
	for id in ways:
		if ways[id].tags.get("amenity", "") == "bicycle_parking":
			var refs = ways[id].refs.slice(1)
			_add_bicycle(result, "way/%s" % id, ways[id].tags, refs.reduce(func(sum, ref): return sum+nodes[ref], Vector2.ZERO)/refs.size(), rect, buildings)
	result.sort_custom(func(a, b): return hash(a.id) < hash(b.id))
	result = result.slice(0, MAX_BICYCLES)
	_add_trains(result, network.tracks, rect, scale)
	return result

static func _add_bicycle(result: Array, id: String, tags: Dictionary, position: Vector2, rect: Rect2, buildings: Array):
	if tags.get("amenity", "") != "bicycle_parking" or hash(id)%RACK_SHARE != 0 or !rect.has_point(position):
		return
	if tags.get("location", "") in [ "underground", "roof", "rooftop" ] or tags.get("indoor", "no") != "no" or int(tags.get("layer", "0")) != 0 or int(tags.get("level", "0")) != 0:
		return
	if !buildings.any(func(building): return Geometry2D.is_point_in_polygon(position, building.points)):
		result.append({ kind = "bicycle", position = position, direction = Vector2.from_angle(0.1*(hash(id)%63)), id = "bicycle/"+id })

# The tile with the middle of a track has its train
static func _add_trains(result: Array, tracks: Array, rect: Rect2, scale: float):
	var candidates = tracks.filter(func(track): return TRACK_SHARES.has(track.service) and MIN_TRACK.has(track.kind) and hash(track.way)%TRACK_SHARES[track.service] == 0 and !track.is_bridge and track.length > MIN_TRACK[track.kind]*scale)
	candidates = candidates.filter(func(track): return rect.has_point(Network.point_at(track, 0.5*track.length, 0.0)))
	candidates.sort_custom(func(a, b): return a.length > b.length)
	for track in candidates.slice(0, MAX_TRAINS):
		var middle = 0.5*track.length
		var direction = (Network.point_at(track, middle+scale, 0.0)-Network.point_at(track, middle-scale, 0.0)).normalized()
		result.append({ kind = "train", position = Network.point_at(track, middle, 0.0), direction = direction, id = "train/way/%s" % track.way, track = track.kind, length = TRACK_PART*track.length })
