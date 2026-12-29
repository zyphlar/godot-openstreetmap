extends RefCounted

# Adds the small signs of freeways, which are the advised speed at the start of a ramp and the names of streets on the bridges above

const Bridges = preload("res://addons/openstreetmap/bridges.gd")
const Network = preload("res://addons/openstreetmap/road_network.gd")
const Lanes = preload("res://addons/openstreetmap/thirdparty/osm2lanes/lanes.gd")

# These are in meters. Ramps get their sign at the first of these distances where it stands clear of other roads
const RAMP_DISTANCES = [ 25.0, 35.0, 45.0, 60.0, 80.0 ]
const BESIDE_ROAD = 1.6
# Names hang on bridges with this much room below them
const MIN_ROOM = 4.0
const MAX_ROOM = 14.0
# Bridges with the same name behind each other share one sign
const SAME_BRIDGE = 60.0
const RAILING = 0.3
# Decks beside each other with a smaller gap and difference in height look like one bridge
const MAX_GAP = 4.0
const MAX_STEP = 1.5

# Returns the number of an advised speed and whether it counts miles, or null
static func parse_speed(value: String):
	var number = value.trim_suffix("mph").strip_edges()
	return { number = str(int(number)), is_miles = value.ends_with("mph") } if number.is_valid_float() and float(number) > 0 else null

# Takes the ends of the pieces at every node, and is_free tells whether a post fits at a place and height
static func add_speeds(signs: Array, ends: Dictionary, nodes: Dictionary, rect: Rect2, scale: float, drives_on_left: bool, is_free: Callable):
	for ref in ends:
		if !rect.has_point(nodes[ref]):
			continue
		for end in ends[ref]:
			var piece = end.piece
			if !end.at_start or piece.advised == null or !piece.is_link or !piece.oneway or piece.length < RAMP_DISTANCES[0]*scale:
				continue
			var arriving = ends[ref].filter(func(other): return !other.at_start and other.piece.level == Network.ROAD)
			# Longer ramps consist of several ways that repeat the speed
			if arriving.any(func(other): return other.piece.is_link and str(other.piece.advised) == str(piece.advised)):
				continue
			var side = -1.0 if drives_on_left else 1.0
			var offset = piece.base_bounds[piece.roadway.x if drives_on_left else piece.roadway.y]+side*BESIDE_ROAD*scale
			for distance in RAMP_DISTANCES:
				var s = distance*scale
				if s > piece.length-0.5*RAMP_DISTANCES[0]*scale:
					break
				var position = Network.point_at(piece, s, offset)
				var height = Network.height_at(piece, s, offset)
				if is_free.call(position, height):
					signs.append({ kind = "advised_speed", position = position, direction = _direction_at(piece, s, scale), height = height, speed = piece.advised, is_exit = arriving.any(func(other): return !other.piece.is_link) })
					break

# Every tile adds the names above its own part of a freeway
static func add_bridge_names(signs: Array, pieces: Array, rect: Rect2, scale: float):
	var bridges = pieces.filter(func(piece): return piece.is_bridge and !piece.is_highway and !piece.is_link)
	var found = [ ]
	for freeway in pieces if bridges.any(func(bridge): return _has_name(bridge)) else [ ]:
		if !freeway.is_highway or freeway.is_link or freeway.is_sunken or freeway.is_tunnel:
			continue
		var crossings = bridges.map(func(bridge): return _find_crossing(freeway, bridge, scale)).filter(func(crossing): return crossing != null)
		for crossing in crossings:
			if !_has_name(crossing.bridge) or !rect.has_point(crossing.position):
				continue
			for forward in [ true, false ]:
				if !freeway.lanes.any(func(lane): return lane.forward == forward and lane.type == Lanes.DRIVING):
					continue
				var direction = crossing.along if forward else -crossing.along
				var edge = _outer_edge(crossing, direction, scale)
				# Sidewalks and bike paths often have a bridge of their own in front of the street
				var is_moving = true
				while is_moving:
					is_moving = false
					for other in crossings:
						var next = _outer_edge(other, direction, scale)
						var ahead = (next.position-edge.position).dot(edge.out)
						if !is_same(other, crossing) and ahead > 0.05*scale and ahead-next.width < MAX_GAP*scale and abs(next.room-edge.room) < MAX_STEP*scale:
							edge = next
							is_moving = true
				found.append({ kind = "bridge_name", position = edge.position, direction = -edge.out, height = edge.height+0.5*Bridges.RAILING_HEIGHT*scale, name = crossing.bridge.name })
	# Drivers only see the first one of several carriageways
	for item in found:
		if !found.any(func(other): return !is_same(other, item) and other.name == item.name and other.direction.dot(item.direction) > 0.7 and (item.position-other.position).dot(item.direction) > 0.5*scale and item.position.distance_to(other.position) < SAME_BRIDGE*scale):
			signs.append(item)

static func _has_name(piece) -> bool:
	return piece.level == Network.ROAD and piece.name != ""

# Returns the side of a bridge that drivers see first
static func _outer_edge(crossing, direction: Vector2, scale: float) -> Dictionary:
	var bridge = crossing.bridge
	var side = 1.0 if crossing.normal.dot(direction) < 0 else -1.0
	var bounds = bridge.bounds[crossing.station]
	var offset = (bounds[-1] if side > 0 else bounds[0])+side*(Network.DECK_EDGE+RAILING)*scale
	return { position = Network.point_at(bridge, crossing.s, offset), out = side*crossing.normal, height = Network.height_at(bridge, crossing.s, offset), room = crossing.room, width = bounds[-1]-bounds[0] }

# Returns where the middle of a bridge passes above a freeway, or null
static func _find_crossing(freeway, bridge, scale: float):
	for i in range(bridge.positions.size()-1):
		for j in range(freeway.positions.size()-1):
			var position = Geometry2D.segment_intersects_segment(bridge.positions[i], bridge.positions[i+1], freeway.positions[j], freeway.positions[j+1])
			if position == null:
				continue
			var along = (freeway.positions[j+1]-freeway.positions[j]).normalized()
			var across = (bridge.positions[i+1]-bridge.positions[i]).normalized()
			var normal = Vector2(-across.y, across.x)
			var s = bridge.s[i]+position.distance_to(bridge.positions[i])
			var room = Network.height_at(bridge, s)-Network.height_at(freeway, freeway.s[j]+position.distance_to(freeway.positions[j]))
			if room > MIN_ROOM*scale and room < MAX_ROOM*scale and abs(normal.dot(along)) > 0.5:
				return { bridge = bridge, room = room, position = position, along = along, normal = normal, s = clamp(s, bridge.s[i], bridge.s[i+1]), station = i }
	return null

static func _direction_at(piece, s: float, scale: float) -> Vector2:
	return (Network.point_at(piece, s, 0.0)-Network.point_at(piece, s-scale, 0.0)).normalized()
