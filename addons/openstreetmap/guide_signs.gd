extends RefCounted

# Reads where lanes and ramps lead, and places overhead signs ahead of the points where highways split

const Elevation = preload("res://addons/openstreetmap/elevation.gd")
const Lanes = preload("res://addons/openstreetmap/thirdparty/osm2lanes/lanes.gd")

# Has to match the levels in road_network.gd
const ROAD = 2

# These are in meters
const DISTANCE = 30.0
const MIN_SPACE = 60.0
# Signs that hang farther to the side belong to another road
const SAME_ROAD = 14.0
const CLEARANCE = 11.0
const POST_DISTANCES = [ 0.8, 2.5, 4.5, 7.0, 9.0, 11.0, 13.0, 15.0 ]
# Posts on a bridge stand on the edge of a deck, which may be the one of an exit beside it
const DECK_POST_DISTANCES = [ 0.5, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0, 13.0, 14.0, 15.0 ]
const MAX_PLACES = 3
const MAX_PANELS = 4
# Lanes that lead to a split of highways within this distance show the routes behind it
const SPLIT_AHEAD = 1000.0
# Mappers write this for lanes that lead nowhere special
const NO_PLACES = [ "", "none" ]
# Blue plates for the values of destination:symbol, and the others only repeat what the names say
const SERVICES = { "hospital": "H", "parking": "P", "fuel": "GAS", "food": "FOOD", "restaurant": "FOOD", "lodging": "LODGING", "hotel": "LODGING", "camping": "CAMPING", "camp_site": "CAMPING", "caravan_site": "CAMPING", "airport": "AIRPORT", "info": "INFO", "information": "INFO", "train_station": "TRAIN", "ferry": "FERRY" }
# The small sign between a highway and its exit stands where they are this far apart
const GORE_WIDTH = 2.6

# Returns null without destinations, or otherwise what applies to the whole road and to each of its lanes from left to right
static func parse(tags: Dictionary):
	var whole = _destination(func(key): return tags.get(key+":forward", tags.get(key, "")))
	whole.exit = tags.get("junction:ref", "")
	whole.services = [ ]
	for symbol in (tags.get("destination:symbol:forward", tags.get("destination:symbol", ""))+";"+tags.get("destination:symbol:lanes", "").replace("|", ";")).split(";", false):
		if SERVICES.has(symbol) and !(SERVICES[symbol] in whole.services):
			whole.services.append(SERVICES[symbol])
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
	# Routes also turn up between the places
	var is_route = func(value): return value.get_slice(" ", 0).length() < 4 and value.get_slice(" ", 0) == value.get_slice(" ", 0).to_upper() and value.get_slice(" ", 1).left(1).is_valid_int()
	var refs = list.call("destination:ref")
	var places = list.call("destination")
	refs.append_array(places.filter(func(value): return is_route.call(value) and !(value in refs)))
	return { refs = refs, to = list.call("destination:ref:to"), streets = list.call("destination:street"), places = places.filter(func(value): return !is_route.call(value)) }

static func is_empty(destination) -> bool:
	return destination.refs.is_empty() and destination.to.is_empty() and destination.streets.is_empty() and destination.places.is_empty()

# Lists the signs for everyone who arrives at a node, and is_free tells whether a post fits at a place and is_open whether nothing hangs above. The look_ahead takes a driving direction and returns what advance_signs.gd finds down the road, and find_names turns the routes of the road that leaves in a direction into ones such as I 405 North
static func signs_at(ends: Array, node_tags: Dictionary, scale: float, is_free: Callable, is_open: Callable, look_ahead: Callable, find_names: Callable) -> Array:
	var result = [ ]
	for end in ends:
		var piece = end.piece
		var forward = !end.at_start
		if !piece.lanes.any(func(lane): return lane.forward == forward and lane.type == Lanes.DRIVING) or piece.length < 8.0*scale:
			continue
		var heading = -_outward(end)
		var ways_out = ends.filter(func(other): return !is_same(other, end) and _outward(other).dot(heading) > 0.3 and other.piece.lanes.any(func(lane): return lane.forward == other.at_start and lane.type == Lanes.DRIVING))
		ways_out.sort_custom(func(a, b): return heading.angle_to(_outward(a)) < heading.angle_to(_outward(b)))
		if ways_out.is_empty():
			continue
		var exit = node_tags.get("ref", "") if node_tags.get("highway", "") == "motorway_junction" else ""
		var has_lanes = forward and piece.guide != null and !piece.guide.lanes.is_empty()
		# The next part of the same road repeats its lanes and gets the sign
		if has_lanes and ways_out.any(func(other): return other.piece.guide != null and str(other.piece.guide.lanes) == str(piece.guide.lanes)):
			continue
		var panels = _branch_panels(ways_out, heading, exit, piece.is_highway) if ways_out.size() > 1 else [ ]
		if has_lanes or (forward and piece.turns.size() > 1 and !panels.is_empty()):
			var names = func(): return find_names.call(_outward(main_branch(ways_out, heading)), piece.routes) if !piece.is_link else [ ]
			panels = _lane_panels(piece, panels, look_ahead.call(heading), names, scale)
		if panels.is_empty():
			continue
		for panel in panels:
			tidy(panel, find_names)
		# The gantry moves away from the split until nothing is above it
		var distance = min(DISTANCE*scale, 0.6*piece.length)
		while distance < piece.length-2.0*scale:
			var gantry = make_gantry(piece, forward, piece.length-distance if forward else distance, panels, scale, is_free, is_open)
			if gantry != null:
				result.append(gantry)
				break
			distance += 12.0*scale
	return result

# Returns null where another road is above
static func make_gantry(piece, forward: bool, s: float, panels: Array, scale: float, is_free: Callable, is_open: Callable):
	var edges = _edges(piece, forward, scale)
	for panel in panels:
		if panel.get("is_only", false) and panel.has("lane_count"):
			panel.center = _lanes_center(piece, forward, panel.lane_count, panel.place > 0.5, scale)
		elif !panel.has("center"):
			panel.center = lerp(edges.x, edges.y, panel.place)
	var position = _point(piece, s)
	var height = height_of(piece, s, scale)
	if !is_open.call(position, height, piece):
		return null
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
	return { kind = "guide", position = position, direction = direction, height = height, posts = posts, panels = panels }

# Returns the small sign where an exit parts from its highway, or null
static func gore_at(ends: Array, node_tags: Dictionary, scale: float, is_free: Callable):
	if node_tags.get("highway", "") != "motorway_junction":
		return null
	var ways_out = ends.filter(func(end): return end.at_start and end.piece.lanes.any(func(lane): return lane.forward and lane.type == Lanes.DRIVING))
	var arriving = ends.filter(func(end): return !end.at_start and end.piece.lanes.any(func(lane): return lane.forward and lane.type == Lanes.DRIVING))
	if ways_out.size() != 2 or arriving.is_empty():
		return null
	var highway = main_branch(ways_out, -_outward(arriving[0]))
	var ramp = ways_out[1] if is_same(ways_out[0], highway) else ways_out[0]
	var main = highway.piece
	var exit = ramp.piece
	var side = signf(_outward(highway).angle_to(_outward(ramp)))
	var s = 8.0*scale
	while s < min(main.length, exit.length, 140.0*scale):
		var a = _point(main, s)
		var b = _point(exit, s)
		var across = (b-a).normalized()
		var from = a+across*max(-main.base_bounds[0], main.base_bounds[-1])
		var to = b-across*max(-exit.base_bounds[0], exit.base_bounds[-1])
		if (to-from).dot(across) > GORE_WIDTH*scale:
			var height = height_of(main, s, scale)
			var position = 0.5*(from+to)
			if height > 0.5*scale or !is_free.call(position, height):
				return null
			var guide = exit.guide
			var number = guide.whole.exit if guide != null and guide.whole.exit != "" else node_tags.get("ref", "")
			return { kind = "exit", position = position, direction = (_point(main, min(s+scale, main.length))-_point(main, s-scale)).normalized(), height = height, exit = number, side = side }
		s += 4.0*scale
	return null

# Returns the road that goes on at a split, because an exit may be straighter than its highway
static func main_branch(ways_out: Array, heading: Vector2):
	var candidates = ways_out.filter(func(end): return !end.piece.is_link)
	if candidates.size() != 1:
		var unnumbered = (ways_out if candidates.is_empty() else candidates).filter(func(end): return end.piece.guide == null or end.piece.guide.whole.exit == "")
		candidates = unnumbered if !unnumbered.is_empty() else ways_out
	return candidates.reduce(func(best, other): return other if best == null or _outward(other).dot(heading) > _outward(best).dot(heading) else best, null)

# Lanes that only lead to an exit get a yellow panel with an arrow for each of them
static func mark_exit_only(panels: Array, turns: Array):
	if turns.size() < 2:
		return
	for panel in panels:
		# Both sides of a split between two highways go on
		if panel.is_exit and panel.can_drop:
			var is_right = panel.place > 0.5
			var count = 0
			while count < turns.size() and is_exit_turn(turns[-1-count if is_right else count], is_right):
				count += 1
			panel.is_only = count > 0 and count < turns.size()
			if panel.is_only:
				panel.lane_count = count
				panel.arrows = range(count).map(func(_i): return panel.arrows[0])

static func is_exit_turn(turn: String, is_right: bool) -> bool:
	return turn.contains("right" if is_right else "left") and !turn.contains("left" if is_right else "right") and !turn.contains("through") and !turn.contains("merge")

# Returns the middle of the outer lanes in meters, seen by the drivers
static func _lanes_center(piece, forward: bool, count: int, is_right: bool, scale: float) -> float:
	var lanes = range(piece.lanes.size()).filter(func(i): return piece.lanes[i].forward == forward and piece.lanes[i].type in [ Lanes.DRIVING, Lanes.BUS ])
	if !forward:
		lanes.reverse()
	lanes = lanes.slice(-min(count, lanes.size())) if is_right else lanes.slice(0, count)
	return lanes.reduce(func(sum, i): return sum+0.5*(piece.base_bounds[i]+piece.base_bounds[i+1])/lanes.size(), 0.0)*(1.0 if forward else -1.0)/scale

# Signs close behind each other would hide each other, and the one with more to read stays
static func thin_out(signs: Array, scale: float) -> Array:
	var size = func(guide): return guide.panels.reduce(func(sum, panel): return sum+1+panel.places.size()+panel.refs.size(), 0)
	signs.sort_custom(func(a, b): return size.call(a) > size.call(b))
	var result = [ ]
	for guide in signs:
		if !result.any(func(other): return other.direction.dot(guide.direction) > 0.7 and other.position.distance_to(guide.position) < MIN_SPACE*scale and abs(other.height-guide.height) < 3.0*scale):
			result.append(guide)
	return result

static func height_of(piece, s: float, scale: float) -> float:
	return Elevation.height_at(piece.elevation, piece.elevation_offset+s)*scale if piece.is_raised else 0.0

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

# Gives each destination one panel above all lanes that lead there. The branches are the panels of the roads that part here
static func _lane_panels(piece, branches: Array, ahead: Array, find_names: Callable, scale: float) -> Array:
	var guide = piece.guide
	var lanes = guide.lanes if guide != null else [ ]
	var count = max(lanes.size(), piece.turns.size())
	var turns = piece.turns if piece.turns.size() == count else [ ]
	var middles = [ ]
	for i in range(piece.lanes.size()):
		if piece.lanes[i].forward and piece.lanes[i].type in [ Lanes.DRIVING, Lanes.BUS ]:
			middles.append(0.5*(piece.base_bounds[i]+piece.base_bounds[i+1])/scale)
	var center_of = func(list):
		var places = list.map(func(i): return middles[clampi(i*middles.size()/count if count != middles.size() else i, 0, middles.size()-1)])
		return 0.5*(places[0]+places[-1])
	var panels = [ ]
	var leaving = { }
	var known = [ ]
	for branch in branches.filter(func(panel): return panel.is_exit):
		var names = _names(branch)
		var word = "left" if branch.side < 0 else "right"
		var leads_off = func(turn): return turn.replace("merge_to_"+word, "").contains(word)
		var has_side = turns.any(leads_off) and !branches.any(func(other): return other.is_exit and !is_same(other, branch) and other.side == branch.side)
		var own = range(count).filter(func(i): return leads_off.call(turns[i]) if has_side else i < lanes.size() and _names(lanes[i]).any(func(place): return place in names))
		var only = own.filter(func(i): return is_exit_turn(turns[i], branch.side > 0) if has_side else _names(lanes[i]).all(func(place): return place in names))
		for i in only:
			leaving[i] = true
		known.append_array(names)
		if own.is_empty():
			panels.append(branch)
			continue
		branch.merge({ center = center_of.call(own), arrows = own.map(func(_i): return branch.side*0.25*PI), is_only = branch.can_drop and !only.is_empty() and only.size() < count, options = own.size()-only.size() }, true)
		panels.append(branch)
	# What's left on the other lanes belongs to roads farther ahead
	var groups = { }
	for i in range(lanes.size()):
		if leaving.has(i):
			continue
		var lane = lanes[i]
		if lane.streets.is_empty() and lane.places.is_empty() and !is_empty(lane):
			var routes_id = str(lane.refs)+str(lane.to)
			if !groups.has(routes_id):
				groups[routes_id] = { lanes = [ ], refs = lane.refs, to = lane.to, streets = [ ], places = [ ], next = null }
			groups[routes_id].lanes.append(i)
		for key in [ "streets", "places" ]:
			for place in lane[key]:
				var place_name = _simplify(place)
				if place_name in known:
					continue
				var next = _find_ahead(ahead, place_name)
				var id = str(lane.refs)+str(lane.to) if !lane.refs.is_empty() or !lane.to.is_empty() else str(next.id) if next != null else str(range(lanes.size()).filter(func(j): return !leaving.has(j) and place_name in _names(lanes[j])))
				if !groups.has(id):
					groups[id] = { lanes = [ ], refs = lane.refs, to = lane.to, streets = [ ], places = [ ], next = next }
				if !(i in groups[id].lanes):
					groups[id].lanes.append(i)
				if !(place in groups[id][key]):
					groups[id][key].append(place)
	# Lanes list some places that the exit ahead leaves out
	for id in groups.keys():
		if groups[id].next == null and groups[id].refs.is_empty() and groups.values().any(func(other): return other.next != null and other.next.is_exit and other.lanes == groups[id].lanes):
			groups.erase(id)
	var through = range(count).filter(func(i): return !leaving.has(i))
	if groups.is_empty() and !through.is_empty():
		for branch in branches.filter(func(panel): return !panel.is_exit):
			groups[""] = { lanes = through, refs = branch.refs, to = branch.to, streets = branch.streets, places = branch.places, next = null, outward = branch.outward }
	var is_named = false
	for group in groups.values():
		var panel = { refs = group.refs, to = group.to, streets = group.streets, places = group.places, exit = "", arrows = group.lanes.map(func(_i): return PI), center = center_of.call(group.lanes), is_exit = false }
		if group.has("outward"):
			panel.outward = group.outward
		var next = group.next
		if next != null and next.is_exit and next.exit != "":
			var whole = next.guide.whole
			panel.merge({ refs = next.refs, to = whole.to, streets = whole.streets, places = whole.places, services = whole.services, exit = next.exit, distance = next.text, meters = next.distance, arrows = [ ], side = next.side, is_left = next.side < 0 }, true)
		elif next != null and panel.refs.is_empty() and panel.to.is_empty():
			panel.merge({ refs = next.refs, to = next.guide.whole.to }, true)
		if panel.refs.is_empty() and (next == null or !next.is_exit) and !is_named:
			is_named = true
			panel.refs = find_names.call()
		panels.append(panel)
	# The exits that are the farthest away have signs of their own later
	while panels.size() > MAX_PANELS and panels.any(func(panel): return panel.has("distance")):
		panels.erase(panels.reduce(func(best, panel): return panel if best == null or panel.get("meters", 0.0) > best.get("meters", 0.0) else best, null))
	for panel in panels:
		if !panel.has("center"):
			var edges = _edges(piece, true, scale)
			panel.center = lerp(edges.x, edges.y, panel.place)
	panels = panels.filter(func(panel): return !is_empty(panel))
	# The next exit hangs on its own side of the ones behind it
	var order = func(panel): return panel.center+(0.1*panel.get("side", 0.0) if !panel.has("distance") else 0.0)
	panels.sort_custom(func(a, b): return order.call(a) < order.call(b))
	return panels

# Places that mappers spell in several ways have to match
static func _simplify(place: String) -> String:
	return place.to_lower().replace(".", "").replace("saint ", "st ")

static func _names(destination) -> Array:
	return (destination.streets+destination.places).map(_simplify)

# Returns what tells drivers the most, which is a numbered exit or else the road with the fewest other places
static func _find_ahead(ahead: Array, place_name: String):
	var found = ahead.filter(func(next): return place_name in _names(next.guide.whole))
	var exits = found.filter(func(next): return next.is_exit and next.exit != "")
	if !exits.is_empty():
		return exits[0]
	# Highways that split far ahead still go the same way here
	return found.filter(func(next): return next.distance < SPLIT_AHEAD).reduce(func(best, next): return next if best == null or _names(next.guide.whole).size() < _names(best.guide.whole).size() else best, null)

# Prepares a panel for drawing, and find_names gets the direction that the panel's road leaves in
static func tidy(panel: Dictionary, find_names: Callable):
	panel.places = panel.places.filter(func(place): return !(place in panel.streets))
	for key in [ "streets", "places" ]:
		panel[key] = panel[key].slice(0, MAX_PLACES)
	if panel.has("outward"):
		var missing = panel.refs.filter(func(route): return !has_direction(route))
		for route in find_names.call(panel.outward, missing) if !missing.is_empty() else [ ]:
			panel.refs = panel.refs.map(func(other): return route if route.begins_with(other+" ") and !has_direction(other) else other)
		panel.erase("outward")
	panel.to = panel.to.filter(func(route): return !(route in panel.refs))

static func has_direction(route: String) -> bool:
	return route.get_slice(" ", route.get_slice_count(" ")-1) in [ "North", "South", "East", "West" ]

# Only highways have exits that need a warning
static func _branch_panels(ways_out, heading, exit, is_highway = true) -> Array:
	var main = main_branch(ways_out, heading)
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
						if !(value in panel[key]):
							panel[key] = panel[key]+[ value ]
		if is_empty(panel):
			continue
		var is_exit = !is_same(way_out, main)
		panel.is_exit = is_exit
		panel.is_link = way_out.piece.is_link
		panel.exit = guide.whole.exit if guide.whole.exit != "" else exit if is_exit else ""
		var turn = (_outward(main) if is_exit else heading).angle_to(_outward(way_out))
		panel.arrows = [ 0.0 if !is_exit and abs(turn) < 0.2 else clamp(turn, -0.35*PI, 0.35*PI) if abs(turn) > 0.5 else sign(turn)*0.5 ]
		# Panels hang over the side that the branch leaves from
		panel.place = 0.5 if ways_out.size() == 1 else lerp(0.12, 0.88, float(i)/(ways_out.size()-1))
		panel.side = signf(turn) if is_exit else 0.0
		# Drivers expect exits on the right, and a yellow plate warns of the others
		panel.is_left = is_exit and turn < 0 and (panel.exit != "" or (panel.is_link and !main.piece.is_link)) and is_highway
		panel.can_drop = panel.is_link and (is_highway or panel.exit != "")
		panel.outward = _outward(way_out)
		panels.append(panel)
	return panels
