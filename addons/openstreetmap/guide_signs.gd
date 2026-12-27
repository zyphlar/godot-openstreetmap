extends RefCounted

# Reads where lanes and ramps lead, and places overhead signs ahead of the points where highways split

const Elevation = preload("res://addons/openstreetmap/elevation.gd")
const Lanes = preload("res://addons/openstreetmap/thirdparty/osm2lanes/lanes.gd")

# These are in meters
const DISTANCE = 30.0
const MIN_SPACE = 60.0
const CLEARANCE = 11.0
const POST_DISTANCES = [ 0.8, 2.5, 4.5, 7.0, 9.0, 11.0, 13.0, 15.0 ]
# Posts on a bridge stand on the edge of a deck, which may be the one of an exit beside it
const DECK_POST_DISTANCES = [ 0.5, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0, 13.0, 14.0, 15.0 ]
const MAX_PLACES = 3
# Mappers write this for lanes that lead nowhere special
const NO_PLACES = [ "", "none" ]

# Returns null without destinations, or otherwise what applies to the whole road and to each of its lanes from left to right
static func parse(tags: Dictionary):
	var whole = _destination(func(key): return tags.get(key+":forward", tags.get(key, "")))
	whole.exit = tags.get("junction:ref", "")
	var values = { }
	var count = 0
	for key in [ "destination", "destination:street", "destination:ref", "destination:ref:to" ]:
		var value = tags.get(key+":lanes:forward", tags.get(key+":lanes", ""))
		if value != "":
			values[key] = value.split("|")
			count = max(count, values[key].size())
	var lanes = [ ]
	for i in range(count):
		lanes.append(_destination(func(key): return values[key][i] if values.has(key) and i < values[key].size() else ""))
	if is_empty(whole) and lanes.all(is_empty):
		return null
	return { whole = whole, lanes = [ ] if lanes.all(is_empty) else lanes, turns = tags.get("turn:lanes:forward", tags.get("turn:lanes", "")).split("|") }

static func _destination(read: Callable) -> Dictionary:
	var list = func(key): return Array(read.call(key).split(";", false)).map(func(value): return value.strip_edges()).filter(func(value): return !(value.to_lower() in NO_PLACES))
	return { refs = list.call("destination:ref"), to = list.call("destination:ref:to"), streets = list.call("destination:street"), places = list.call("destination").slice(0, MAX_PLACES) }

static func is_empty(destination) -> bool:
	return destination.refs.is_empty() and destination.to.is_empty() and destination.streets.is_empty() and destination.places.is_empty()

# Lists the signs for everyone who arrives at a node, and is_free tells whether a post fits at a place and is_open whether nothing hangs above
static func signs_at(ends: Array, node_tags: Dictionary, scale: float, is_free: Callable, is_open: Callable) -> Array:
	var result = [ ]
	for end in ends:
		var piece = end.piece
		var forward = !end.at_start
		if !piece.lanes.any(func(lane): return lane.forward == forward and lane.type == Lanes.DRIVING) or piece.length < 8.0*scale:
			continue
		var heading = -_outward(end)
		var ways_out = ends.filter(func(other): return !is_same(other, end) and _outward(other).dot(heading) > 0.3 and other.piece.lanes.any(func(lane): return lane.forward == other.at_start and lane.type == Lanes.DRIVING))
		ways_out.sort_custom(func(a, b): return heading.angle_to(_outward(a)) < heading.angle_to(_outward(b)))
		var exit = node_tags.get("ref", "") if node_tags.get("highway", "") == "motorway_junction" else ""
		var panels = [ ]
		if forward and piece.guide != null and !piece.guide.lanes.is_empty():
			# The next part of the same road repeats its lanes and gets the sign
			if !ways_out.any(func(other): return other.piece.guide != null and str(other.piece.guide.lanes) == str(piece.guide.lanes)):
				panels = _lane_panels(piece, scale)
		elif ways_out.size() > 1:
			panels = _branch_panels(ways_out, heading, exit)
		if panels.is_empty():
			continue
		var edges = _edges(piece, forward, scale)
		for panel in panels:
			if !panel.has("center"):
				panel.center = lerp(edges.x, edges.y, panel.place)
		# The gantry moves away from the split until nothing is above it
		var distance = min(DISTANCE*scale, 0.6*piece.length)
		while distance < piece.length-2.0*scale:
			var s = piece.length-distance if forward else distance
			var position = _point(piece, s)
			var height = Elevation.height_at(piece.elevation, piece.elevation_offset+s)*scale if piece.is_raised else 0.0
			if is_open.call(position, height, piece):
				var ahead = _point(piece, min(s+scale, piece.length))-_point(piece, max(s-scale, 0.0))
				var direction = ahead.normalized()*(1.0 if forward else -1.0)
				var posts = [ ]
				for side in [ -1.0, 1.0 ]:
					var edge = edges.x if side < 0 else edges.y
					for extra in POST_DISTANCES if height < scale else DECK_POST_DISTANCES:
						if is_free.call(position+(edge+side*extra)*scale*Vector2(-direction.y, direction.x), height):
							posts.append(edge+side*extra)
							break
				if posts.is_empty():
					posts = [ edges.x-0.5, edges.y+0.5 ]
				result.append({ kind = "guide", position = position, direction = direction, height = height, posts = posts, panels = panels })
				break
			distance += 12.0*scale
	return result

# Signs close behind each other would hide each other, and the one with more to read stays
static func thin_out(signs: Array, scale: float) -> Array:
	var size = func(guide): return guide.panels.reduce(func(sum, panel): return sum+1+panel.places.size()+panel.refs.size(), 0)
	signs.sort_custom(func(a, b): return size.call(a) > size.call(b))
	var result = [ ]
	for guide in signs:
		if !result.any(func(other): return other.direction.dot(guide.direction) > 0.7 and other.position.distance_to(guide.position) < MIN_SPACE*scale and abs(other.height-guide.height) < 3.0*scale):
			result.append(guide)
	return result

static func _point(piece, s: float) -> Vector2:
	var i = clampi(piece.distances.bsearch(s)-1, 0, piece.distances.size()-2)
	return piece.points[i].lerp(piece.points[i+1], inverse_lerp(piece.distances[i], piece.distances[i+1], s))

static func _outward(end) -> Vector2:
	var points = end.piece.points
	return (points[1]-points[0]).normalized() if end.at_start else (points[-2]-points[-1]).normalized()

# Returns the left and right curb in meters, seen by the drivers
static func _edges(piece, forward, scale) -> Vector2:
	var edges = Vector2(piece.base_bounds[piece.roadway.x], piece.base_bounds[piece.roadway.y])/scale
	return edges if forward else Vector2(-edges.y, -edges.x)

# Neighboring lanes to the same places share a panel with an arrow above each lane
static func _lane_panels(piece, scale) -> Array:
	var centers = [ ]
	for i in range(piece.lanes.size()):
		if piece.lanes[i].forward and piece.lanes[i].type in [ Lanes.DRIVING, Lanes.BUS ]:
			centers.append(0.5*(piece.base_bounds[i]+piece.base_bounds[i+1])/scale)
	var panels = [ ]
	var last = ""
	var lanes = piece.guide.lanes
	for i in range(lanes.size()):
		var center = centers[clampi(i*centers.size()/lanes.size(), 0, centers.size()-1)] if lanes.size() != centers.size() else centers[i]
		var turn = piece.guide.turns[i] if i < piece.guide.turns.size() else ""
		if str(lanes[i]) != last:
			last = str(lanes[i])
			panels.append(lanes[i].duplicate())
			panels[-1].merge({ exit = "", arrows = [ ], centers = [ ] })
		panels[-1].centers.append(center)
		panels[-1].arrows.append(_arrow(turn))
	for panel in panels:
		panel.center = 0.5*(panel.centers[0]+panel.centers[-1])
		panel.erase("centers")
	return panels.filter(func(panel): return !is_empty(panel))

# Returns an angle to the right of straight up, and lanes that go straight on have arrows that point down at them
static func _arrow(turn: String) -> float:
	if turn.contains("through") or turn in [ "", "none" ]:
		return PI
	return -0.25*PI if turn.contains("left") else 0.25*PI

static func _branch_panels(ways_out, heading, exit) -> Array:
	var straightest = ways_out.reduce(func(best, other): return other if best == null or _outward(other).dot(heading) > _outward(best).dot(heading) else best, null)
	var panels = [ ]
	for i in range(ways_out.size()):
		var way_out = ways_out[i]
		var guide = way_out.piece.guide
		if guide == null or !way_out.at_start:
			continue
		var panel = guide.whole.duplicate()
		if is_empty(panel):
			for lane in guide.lanes:
				for key in [ "refs", "to", "streets", "places" ]:
					for value in lane[key]:
						if !(value in panel[key]) and panel[key].size() < MAX_PLACES:
							panel[key] = panel[key]+[ value ]
		if is_empty(panel):
			continue
		var is_exit = !is_same(way_out, straightest)
		panel.exit = guide.whole.exit if guide.whole.exit != "" else exit if is_exit else ""
		var turn = heading.angle_to(_outward(way_out))
		panel.arrows = [ 0.0 if !is_exit and abs(turn) < 0.2 else clamp(turn, -0.35*PI, 0.35*PI) if abs(turn) > 0.5 else sign(turn)*0.5 ]
		# Panels hang over the side that the branch leaves from
		panel.place = 0.5 if ways_out.size() == 1 else lerp(0.12, 0.88, float(i)/(ways_out.size()-1))
		panels.append(panel)
	return panels
