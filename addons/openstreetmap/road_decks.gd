extends RefCounted

# Knows how high the surface of the roads around a tile is, for buildings that stand on a road or carry one
# building_parts.gd asks it where toll booths and the piers and anchorages of bridges start and end

const Elevation = preload("res://addons/openstreetmap/elevation.gd")
const Network = preload("res://addons/openstreetmap/road_network.gd")
const Lanes = preload("res://addons/openstreetmap/thirdparty/osm2lanes/lanes.gd")

var roads = [ ]
var scale : float

func _init(ways: Dictionary, nodes: Dictionary, elevations: Dictionary, new_scale: float):
	scale = new_scale
	for id in ways:
		var way = ways[id]
		if way.tags.has("highway") and !(way.tags.highway in Network.PATHS+Network.HIDDEN) and way.refs.size() > 1 and way.tags.get("tunnel", "no") in [ "no", "" ] and way.tags.get("area", "no") != "yes":
			roads.append({ way = way, nodes = nodes, profile = elevations.get(id), box = Elevation._box(way, nodes), half_width = Elevation._half_width(way, scale) })

# Returns the surface of the closest road in units above the sea and the distance to its edge, or null when none is within reach. Points on a road have a negative distance
func near(p: Vector2, reach: float):
	var best = null
	for road in roads:
		if !road.box.grow(road.half_width+reach).has_point(p):
			continue
		var place = Elevation._closest_place(p, road.way, road.nodes)
		var gap = place.offset-road.half_width
		if gap < reach and (best == null or gap < best.gap):
			best = { gap = gap, height = 0.0 if road.profile == null else scale*(Elevation.height_at(road.profile, place.distance)+Elevation.height_at(road.profile, place.distance, "grounds")) }
	return best
