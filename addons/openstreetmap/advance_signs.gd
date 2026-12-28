extends RefCounted

# Announces highway exits half a mile and a mile ahead, also when they lie several tiles away. The map server adds the highways around a tile to its map

const Guides = preload("res://addons/openstreetmap/guide_signs.gd")

# These are in meters
const MILE = 1609.344
# Signs closer than 800 feet hide each other, and exits closer than that share a sign
const SPACE = 244.0
# The sign at the exit itself needs less space
const EXIT_SPACE = 170.0
const SHIFTS = [ 0.0, 60.0, -60.0, 120.0, -120.0 ]
# Gantries move by this much to get out from below a bridge
const NUDGES = [ 0.0, 12.0, -12.0, 24.0, -24.0, 40.0, -40.0, 60.0 ]
# Drivers need a clear view of a sign from these distances
const VIEWS = [ 15.0, 30.0, 45.0 ]
const MAX_SHARED = 3
# Signs keep this distance from a split behind them, and need this distance to their own exit
const SPLIT_SPACE = 100.0
const MIN_DISTANCE = 250.0
# Signs may follow this closely behind another exit
const BEHIND_SPACE = 40.0
const MILES_AREA = Rect2(-125.0, 24.5, 58.0, 24.5)

# Returns the ways and nodes from the highways element of a map, with positions in tile units
static func parse(text: String, to_position: Callable) -> Dictionary:
	var result = { nodes = { }, exits = { }, ways = { }, uses_miles = false }
	var data = JSON.parse_string(text) if text != "" else null
	if !data is Dictionary:
		return result
	for node in data.nodes:
		result.nodes[node[0]] = to_position.call(node[2], node[1])
		if node.size() > 3:
			result.exits[node[0]] = node[3]
	for way in data.ways:
		var tags = way[2]
		var refs = way[1]
		if refs.size() < 2:
			continue
		if tags.get("oneway", "") == "-1":
			refs.reverse()
		var is_link = tags.highway.ends_with("_link")
		result.uses_miles = result.uses_miles or tags.get("maxspeed", "").ends_with("mph")
		# Exits of roads with traffic in both directions are ordinary turns
		result.ways[way[0]] = { id = way[0], refs = refs, tags = tags, is_link = is_link, is_main = !is_link and (tags.highway == "motorway" or tags.get("oneway", "") in [ "yes", "-1", "1" ]), rank = 0 if tags.highway.begins_with("motorway") else 1 }
	return result

# Returns the places of the signs around a tile as positions, driving directions and panels. Every tile picks the same places
static func plan(highways: Dictionary, scale: float) -> Array:
	var starts = { }
	var ends = { }
	for id in highways.ways:
		var way = highways.ways[id]
		for entry in [ [ starts, way.refs[0] ], [ ends, way.refs[-1] ] ]:
			if !entry[0].has(entry[1]):
				entry[0][entry[1]] = [ ]
			entry[0][entry[1]].append(way)
	var exits = { }
	for ref in starts:
		var exit = _find_exit(highways, ref, starts[ref], ends.get(ref, [ ]), scale)
		if exit != null:
			exits[ref] = exit
	for ref in exits:
		exits[ref].path = _walk_back(highways, exits[ref], starts, ends, scale)
	# Exits that follow closely behind another share its signs
	var followers = { }
	var following = { }
	for ref in exits:
		var before = 0.0
		for step in exits[ref].path:
			before = step.to
			if exits.has(step.way.refs[0]) and step.to < SPACE:
				var leader = step.way.refs[0]
				if !followers.has(leader):
					followers[leader] = [ ]
				followers[leader].append([ step.to, ref ])
				following[ref] = true
	var wanted = [ ]
	for ref in exits:
		if following.has(ref):
			continue
		var exit = exits[ref]
		var targets = ([ 0.5*MILE, MILE ] if highways.uses_miles else [ 500.0, 1000.0 ]).slice(0, 2 if exit.rank == 0 else 1)
		# The first sign moves closer where the highway only starts after a split
		var room = exit.path[-1].to-SPLIT_SPACE
		if room < targets[0] and room > MIN_DISTANCE:
			targets = [ room ]
		for target in targets:
			var panels = exit.panels.map(func(panel): return panel.duplicate(true))
			for panel in panels:
				if panel.get("is_only", false) and !_has_lanes(exit, target):
					panel.is_only = false
					panel.arrows = [ ]
			if followers.has(ref):
				var rows = [ ]
				var all = [ [ 0.0, ref ] ]+followers[ref]
				all.sort()
				for entry in all.slice(0, MAX_SHARED):
					for panel in exits[entry[1]].panels:
						rows.append([ _name_of(panel), distance_text(target+entry[0], highways.uses_miles, true) ])
				panels = [ panels[0] ]
				panels[0].merge({ exit = "", refs = [ ], to = [ ], streets = [ ], places = [ ], list = rows, is_only = false, arrows = [ ] }, true)
			else:
				for panel in panels:
					panel.distance = distance_text(target, highways.uses_miles)
			wanted.append({ target = target, ref = ref, path = exit.path, panels = panels })
	# The signs closest to their exit come first
	wanted.sort_custom(func(a, b): return a.target < b.target if a.target != b.target else a.ref < b.ref)
	var signs = [ ]
	for candidate in wanted:
		for shift in SHIFTS:
			var place = _place_on(highways, candidate.path, candidate.target+shift, scale)
			if place == null:
				continue
			var is_near = func(position, direction, space): return position.distance_to(place.position) < space*scale and direction.dot(place.direction) > 0.7
			if signs.any(func(other): return is_near.call(other.position, other.direction, SPACE)) or exits.values().any(func(exit): return is_near.call(highways.nodes[exit.ref], exit.heading, EXIT_SPACE if place.direction.dot(highways.nodes[exit.ref]-place.position) > 0 else BEHIND_SPACE)):
				continue
			place.panels = candidate.panels
			signs.append(place)
			break
	return signs

# Returns the panels for the roads that leave a highway at a node, or null
static func _find_exit(highways, ref, ways_out, ways_in, scale):
	var arriving = ways_in.filter(func(way): return way.is_main)
	if arriving.is_empty() or ways_out.size() < 2:
		return null
	var way = arriving[0]
	var heading = _direction(highways, way, way.refs.size()-2)
	# These look like the ends of the pieces that guide_signs.gd works with
	var branches = [ ]
	for other in ways_out:
		var direction = _direction(highways, other, 0)
		if direction.dot(heading) > 0.3:
			branches.append({ at_start = true, is_link = other.is_link, piece = { is_link = other.is_link, points = [ highways.nodes[other.refs[0]], highways.nodes[other.refs[0]]+direction ], guide = Guides.parse(other.tags) } })
	if branches.size() < 2:
		return null
	branches.sort_custom(func(a, b): return heading.angle_to(Guides._outward(a)) < heading.angle_to(Guides._outward(b)))
	var is_split = branches.all(func(branch): return branch.is_link == branches[0].is_link)
	var panels = Guides._branch_panels(branches, heading, highways.exits.get(ref, "")).filter(func(panel): return panel.is_exit or is_split)
	if panels.is_empty():
		return null
	Guides.mark_exit_only(panels, way.tags.get("turn:lanes", "").split("|"))
	for panel in panels:
		panel.side = signf(panel.place-0.5)
		# Arrows that point down tell which lanes lead to the exit
		panel.arrows = panel.arrows.map(func(_arrow): return PI) if panel.get("is_only", false) else [ ]
	return { ref = ref, way = way, heading = heading, panels = panels, rank = way.rank }

static func _direction(highways, way, i) -> Vector2:
	return (highways.nodes[way.refs[i+1]]-highways.nodes[way.refs[i]]).normalized()

# Tells whether the lanes of an exit already exist this many meters before it, because the last ramp often brings them along
static func _has_lanes(exit, distance: float) -> bool:
	return exit.path.all(func(step): return !step.has_ramp or step.to > distance+SHIFTS.max())

# Follows a highway against the traffic up to the place where it splits from another one, and lists its ways with the distances of their ends from the exit in meters
static func _walk_back(highways, exit, starts, ends, scale) -> Array:
	var path = [ ]
	var way = exit.way
	var distance = 0.0
	var known = { }
	while way != null and !known.has(way.id) and distance < MILE+SHIFTS.max():
		known[way.id] = true
		var length = 0.0
		for i in range(way.refs.size()-1):
			length += highways.nodes[way.refs[i]].distance_to(highways.nodes[way.refs[i+1]])/scale
		path.append({ way = way, from = distance, to = distance+length, has_ramp = ends.get(way.refs[0], [ ]).size() > 1 })
		distance += length
		if starts[way.refs[0]].filter(func(other): return other.is_main).size() > 1:
			break
		var direction = _direction(highways, way, 0)
		var best = 0.5
		var next = null
		for other in ends.get(way.refs[0], [ ]):
			var straight = _direction(highways, other, other.refs.size()-2).dot(direction)
			if other.is_main and straight > best:
				best = straight
				next = other
		way = next
	return path

# Returns a place on the highway this many meters before the exit
static func _place_on(highways, path, distance, scale):
	for step in path:
		if distance > step.to:
			continue
		var left = (distance-step.from)*scale
		for i in range(step.way.refs.size()-2, -1, -1):
			var from = highways.nodes[step.way.refs[i]]
			var to = highways.nodes[step.way.refs[i+1]]
			var length = from.distance_to(to)
			if left <= length:
				return { position = to.lerp(from, left/max(length, 0.0001)), direction = (to-from).normalized(), refs = [ step.way.refs[i], step.way.refs[i+1] ] }
			left -= length
	return null

static func _name_of(panel) -> String:
	for list in [ panel.streets, panel.places, panel.refs, panel.to ]:
		if !list.is_empty():
			return list[0]
	return ""

# Miles come in quarters, and the short form is for lists
static func distance_text(meters: float, uses_miles: bool, is_short = false) -> String:
	if !uses_miles:
		return "%d m" % snappedi(meters, 100) if meters < 1000.0 else "%d km" % roundi(meters/1000.0)
	var quarters = max(1, roundi(4.0*meters/MILE))
	var parts = [ ]
	if quarters >= 4:
		parts.append(str(quarters/4))
	if quarters%4 > 0:
		parts.append([ "1/4", "1/2", "3/4" ][quarters%4-1])
	return " ".join(parts)+("" if is_short else " MILE" if quarters <= 4 else " MILES")

# Returns the signs that stand in a tile
static func build(highways: Dictionary, pieces: Array, rect: Rect2, scale: float, is_free: Callable, is_open: Callable) -> Array:
	var result = [ ]
	for place in plan(highways, scale):
		if !rect.has_point(place.position):
			continue
		var best = null
		for piece in pieces:
			# Pieces that were cut have a name at the cut that starts with the node behind it
			if piece.level != Guides.ROAD or !piece.refs.any(func(ref): return ref.get_slice(" ", 0) in place.refs):
				continue
			for i in range(piece.points.size()-1):
				var along = piece.points[i+1]-piece.points[i]
				var closest = Geometry2D.get_closest_point_to_segment(place.position, piece.points[i], piece.points[i+1])
				var distance = closest.distance_to(place.position)
				if abs(along.normalized().dot(place.direction)) > 0.95 and distance < scale and (best == null or distance < best.distance):
					best = { piece = piece, distance = distance, s = piece.distances[i]+closest.distance_to(piece.points[i]), forward = along.dot(place.direction) > 0 }
		if best == null:
			continue
		var gantry = null
		# Bridges in front of a sign hide it, and it only stands behind one when there's no other place
		for views in [ VIEWS, [ ] ]:
			for nudge in NUDGES:
				var s = best.s+nudge*scale
				if gantry == null and s > 0 and s < best.piece.length and views.all(func(view): return _is_clear(best, s-view*scale*(1.0 if best.forward else -1.0), scale, is_open)):
					gantry = Guides.make_gantry(best.piece, best.forward, s, place.panels, scale, is_free, is_open)
		if gantry != null:
			result.append(gantry)
	return result

static func _is_clear(place, s: float, scale: float, is_open: Callable) -> bool:
	s = clamp(s, 0.0, place.piece.length)
	return is_open.call(Guides._point(place.piece, s), Guides.height_of(place.piece, s, scale), place.piece)
