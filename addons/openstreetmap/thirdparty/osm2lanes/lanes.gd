extends RefCounted

# Turns the tags of an OSM way into its lanes from left to right, see NOTICE.md for origin and license

enum { DRIVING, PARKING, SIDEWALK, SHOULDER, BIKING, BUS, SHARED_LEFT_TURN, CONSTRUCTION, LIGHT_RAIL, BUFFER, FOOTWAY, SHARED_USE }

const PARKING_ORIENTATIONS = [ "parallel", "diagonal", "perpendicular" ]
const SEPARATIONS = [ "bollard", "vertical_panel", "kerb", "separation_kerb", "planter", "tree_row", "grass_verge", "guard_rail", "jersey_barrier", "railing", "barred_area", "dashed_line", "solid_line" ]

# Separations of bike lanes that stand in the way of cars, and what they look like
const BARRIERS = {
	"bollard": "posts", "flex_post": "posts", "vertical_panel": "posts", "kerb": "curb", "separation_kerb": "curb", "planter": "curb", "tree_row": "curb",
	"grass_verge": "curb", "guard_rail": "curb", "jersey_barrier": "curb", "railing": "curb", "bump": "curb", "structure": "curb",
}
const SHARED_LANES = [ "shared_lane" ]

# Every lane has a type, a forward flag, a width in meters, a list of turns and a parking orientation. Buffers beside bike lanes have a barrier, and lanes with a painted bicycle for everyone are shared
static func parse(tags: Dictionary, drive_on_left: bool) -> Array:
	var sides = _non_motorized_road(tags)
	if sides != null:
		_add_sidewalks_and_shoulders(sides, tags, drive_on_left)
		return _apply_width(_assemble(sides, drive_on_left), tags)
	sides = _create_driving_lanes(tags, drive_on_left)
	if sides.driving_lane == CONSTRUCTION:
		return _apply_width(_assemble(sides, drive_on_left), tags)
	_add_bus_lanes(sides, tags, drive_on_left)
	_add_bike_lanes(sides, tags, drive_on_left)
	if sides.driving_lane == DRIVING:
		_add_parking_lanes(sides, tags, drive_on_left)
	_add_sidewalks_and_shoulders(sides, tags, drive_on_left)
	_apply_turns(sides.forward, tags.get("turn:lanes:forward", ""), drive_on_left)
	_apply_turns(sides.backward, tags.get("turn:lanes:backward", ""), drive_on_left)
	var lanes = _assemble(sides, drive_on_left)
	if sides.oneway:
		_apply_turns(lanes, tags.get("turn:lanes", tags.get("turn", "")), false)
	_apply_busway_lanes(lanes, tags, sides.oneway, drive_on_left)
	return _apply_width(lanes, tags)

# True for the part of the road between the curbs
static func is_roadway(lane: Dictionary) -> bool:
	return lane.type != SIDEWALK and lane.type != FOOTWAY

static func _lane(type: int, forward: bool) -> Dictionary:
	return { type = type, forward = forward, width = 0.0, turns = [ ], orientation = "", barrier = "", is_shared = false }

static func _is(tags, key, values) -> bool:
	return tags.has(key) and tags[key] in values

static func _count(tags, key) -> int:
	return int(tags[key]) if tags.has(key) and tags[key].is_valid_int() else -1

# Sides are ordered from the center of the road outwards
static func _assemble(sides, drive_on_left) -> Array:
	var left = sides.forward if drive_on_left else sides.backward
	var right = sides.backward if drive_on_left else sides.forward
	left = left.duplicate()
	left.reverse()
	return left+right

static func _non_motorized_road(tags):
	var forward = [ ]
	var backward = [ ]
	if _is(tags, "highway", [ "cycleway" ]):
		if !_is(tags, "segregated", [ "yes" ]) and (_is(tags, "segregated", [ "no" ]) or _is(tags, "foot", [ "designated", "yes" ])):
			forward.append(_lane(SHARED_USE, true))
		else:
			_add_bike_path(forward, backward, tags)
	elif _is(tags, "highway", [ "footway", "path", "pedestrian" ]) and _is(tags, "segregated", [ "yes" ]) and _is(tags, "bicycle", [ "designated" ]):
		_add_bike_path(forward, backward, tags)
	elif _is(tags, "highway", [ "footway" ]) and _is(tags, "footway", [ "crossing", "sidewalk" ]):
		forward.append(_lane(SIDEWALK, true))
	elif _is(tags, "highway", [ "footway", "path", "pedestrian", "steps", "track" ]):
		forward.append(_lane(SHARED_USE if _is(tags, "bicycle", [ "designated", "yes", "dismount" ]) else FOOTWAY, true))
	if forward.is_empty():
		return null
	return { forward = forward, backward = backward, oneway = false, driving_lane = DRIVING }

# Paths with separate sides for bicycles and people get both
static func _add_bike_path(forward: Array, backward: Array, tags: Dictionary):
	forward.append(_lane(BIKING, true))
	if !_is(tags, "oneway", [ "yes" ]):
		backward.append(_lane(BIKING, false))
	if _is(tags, "segregated", [ "yes" ]):
		forward.append(_lane(FOOTWAY, true))

static func _create_driving_lanes(tags, drive_on_left) -> Dictionary:
	var oneway = _is(tags, "oneway", [ "yes", "reversible", "-1" ]) or _is(tags, "junction", [ "roundabout", "circular" ]) or _is(tags, "highway", [ "motorway" ])
	var center_turn = _is(tags, "lanes:both_ways", [ "1" ]) or _is(tags, "centre_turn_lane", [ "yes" ])
	var total = _count(tags, "lanes")
	# Odd totals include the center turn lane
	if center_turn and total > 2 and total % 2 == 1:
		total -= 1
	var forward_count = _count(tags, "lanes:forward")
	var backward_count = _count(tags, "lanes:backward")
	if forward_count < 0 and tags.has("turn:lanes:forward"):
		forward_count = tags["turn:lanes:forward"].split("|").size()
	if backward_count < 0 and tags.has("turn:lanes:backward"):
		backward_count = tags["turn:lanes:backward"].split("|").size()
	if total < 0 and oneway and tags.has("turn:lanes"):
		total = tags["turn:lanes"].split("|").size()
	var extra_forward = 0
	var extra_backward = 0
	if !_is(tags, "access", [ "no" ]):
		if _is(tags, "busway", [ "lane" ]) or _is(tags, "busway:both", [ "lane" ]):
			extra_forward = 1
			extra_backward = 1
		if _is(tags, "busway:left" if drive_on_left else "busway:right", [ "lane" ]):
			extra_forward = 1
		if _is(tags, "busway:right" if drive_on_left else "busway:left", [ "lane" ]):
			extra_backward = 1
	# A narrow two way road where both directions share the only lane
	var single = total == 1 and !oneway and forward_count < 0 and backward_count < 0
	if forward_count < 0:
		if total > 0:
			if oneway or single:
				forward_count = total
			elif backward_count >= 0:
				forward_count = max(total-backward_count, 1)
			else:
				forward_count = (total+1)/2
		else:
			forward_count = 1+extra_forward
	if backward_count < 0:
		if oneway or single:
			backward_count = max(total-forward_count, 0)
		elif total > 0:
			backward_count = max(total-forward_count, 1)
		else:
			backward_count = 1+extra_backward
	var driving_lane = DRIVING
	if _is(tags, "access", [ "no" ]) and (_is(tags, "bus", [ "yes", "designated" ]) or _is(tags, "psv", [ "yes", "designated" ])):
		driving_lane = BUS
	elif tags.get("motor_vehicle:conditional", "").begins_with("no") and _is(tags, "bus", [ "yes" ]):
		driving_lane = BUS
	elif _is(tags, "highway", [ "construction" ]):
		driving_lane = CONSTRUCTION
	var forward = [ ]
	var backward = [ ]
	if center_turn:
		forward.append(_lane(SHARED_LEFT_TURN, true))
	for i in range(forward_count):
		forward.append(_lane(driving_lane, true))
	for i in range(backward_count):
		backward.append(_lane(driving_lane, false))
	return { forward = forward, backward = backward, oneway = oneway, driving_lane = driving_lane }

static func _add_bus_lanes(sides, tags, drive_on_left):
	var spec = tags.get("bus:lanes:forward", tags.get("psv:lanes:forward", ""))
	if spec == "" and sides.oneway:
		spec = tags.get("bus:lanes", tags.get("psv:lanes", ""))
	_designate_bus_lanes(sides.forward, spec, drive_on_left)
	_designate_bus_lanes(sides.backward, tags.get("bus:lanes:backward", tags.get("psv:lanes:backward", "")), drive_on_left)

static func _designate_bus_lanes(side, spec, drive_on_left):
	var parts = Array(spec.split("|"))
	# Parts go from left to right, so driving on the left needs them from the center outwards
	if drive_on_left:
		parts.reverse()
	var driving = side.filter(func(lane): return lane.type != SHARED_LEFT_TURN)
	if parts.size() == driving.size():
		for i in range(parts.size()):
			if parts[i] == "designated":
				driving[i].type = BUS

static func _apply_busway_lanes(lanes, tags, oneway, drive_on_left):
	var both = _is(tags, "busway:both", [ "lane" ]) or (_is(tags, "busway", [ "lane" ]) and !oneway)
	var forwards_only = _is(tags, "busway", [ "lane" ]) and oneway
	if both or _is(tags, "busway:left", [ "lane" ]) or (forwards_only and drive_on_left):
		for lane in lanes:
			if lane.type == DRIVING:
				lane.type = BUS
				break
	if both or _is(tags, "busway:right", [ "lane" ]) or (forwards_only and !drive_on_left):
		for i in range(lanes.size()-1, -1, -1):
			if lanes[i].type == DRIVING:
				lanes[i].type = BUS
				break

static func _add_bike_lanes(sides, tags, drive_on_left):
	var forward = sides.forward
	var backward = sides.backward
	var two_way = _is(tags, "oneway:bicycle", [ "no" ])
	if _is(tags, "cycleway", [ "lane", "track" ]):
		forward.append(_lane(BIKING, true))
		if !backward.is_empty():
			backward.append(_lane(BIKING, false))
	elif _is(tags, "cycleway:both", [ "lane", "track" ]):
		forward.append(_lane(BIKING, true))
		backward.append(_lane(BIKING, false))
	else:
		if _is(tags, "cycleway:right", [ "lane", "track" ]):
			var contraflow = two_way or _is(tags, "cycleway:right:oneway", [ "no" ])
			if drive_on_left:
				if contraflow:
					backward.append(_lane(BIKING, true))
				backward.append(_lane(BIKING, false))
			else:
				if contraflow:
					forward.append(_lane(BIKING, false))
				forward.append(_lane(BIKING, true))
		if _is(tags, "cycleway:left", [ "opposite_lane" ]) or _is(tags, "cycleway", [ "opposite_lane" ]):
			if drive_on_left:
				forward.append(_lane(BIKING, true))
			else:
				backward.append(_lane(BIKING, false))
		if _is(tags, "cycleway:left", [ "lane", "opposite_track", "track" ]):
			var contraflow = two_way or _is(tags, "cycleway:left:oneway", [ "no" ])
			if drive_on_left:
				if contraflow:
					forward.append(_lane(BIKING, false))
				forward.append(_lane(BIKING, true))
			elif contraflow:
				backward.append(_lane(BIKING, true))
				backward.append(_lane(BIKING, false))
			elif sides.oneway:
				forward.push_front(_lane(BIKING, true))
			else:
				backward.append(_lane(BIKING, false))
	_add_buffer(forward, tags.get("cycleway:right:separation:left", ""), true, 0)
	_add_buffer(backward, tags.get("cycleway:left:separation:left", ""), false, 0)
	_add_buffer(forward, tags.get("cycleway:left:separation:right", ""), true, 1)
	_separate(forward, tags, "left" if drive_on_left else "right")
	_separate(backward, tags, "right" if drive_on_left else "left")

# Puts a buffer between a bike lane and the cars, or marks the lane that bicycles share with them. This isn't part of the original
static func _separate(side: Array, tags: Dictionary, name: String):
	var get_tag = func(part, where = name):
		for key in [ "cycleway:"+where+part, "cycleway:both"+part, "cycleway"+part ]:
			if tags.has(key):
				return tags[key]
		return ""
	var first = -1
	for i in range(side.size()):
		if side[i].type == BIKING:
			first = i
			break
	if first < 0:
		for i in range(side.size()-1, -1, -1):
			if get_tag.call("") in SHARED_LANES and side[i].type == DRIVING:
				side[i].is_shared = true
				return
		return
	# One-way streets can have the bike lane on the other side
	var is_inside = first == 0
	var where = name if !is_inside else "left" if name == "right" else "right"
	var last = first
	while last < side.size()-1 and side[last+1].type == BIKING:
		last += 1
	if is_inside and last == side.size()-1:
		return
	var barrier = ""
	for part in [ ":separation:"+("right" if where == "left" else "left"), ":separation:both", ":separation" ]:
		if barrier == "":
			barrier = BARRIERS.get(get_tag.call(part, where), "")
	if barrier == "" and get_tag.call("", where) in [ "track", "opposite_track" ]:
		barrier = "curb"
	var place = last+1 if is_inside else first
	var beside = side[place] if is_inside else side[first-1] if first > 0 else null
	if beside != null and beside.type == BUFFER:
		beside.barrier = barrier
		return
	var buffer = get_tag.call(":buffer", where)
	if barrier != "" or !(buffer in [ "", "no", "none", "0" ]):
		side.insert(place, _lane(BUFFER, side[first].forward))
		side[place].barrier = barrier
		side[place].width = clamp(float(buffer), 0.5, 2.0) if buffer.is_valid_float() else 0.9

static func _add_buffer(side, separation, forward, offset):
	if separation in SEPARATIONS:
		for i in range(side.size()):
			if side[i].type == BIKING:
				side.insert(i+offset, _lane(BUFFER, forward))
				return

static func _add_parking_lanes(sides, tags, drive_on_left):
	for side in [ "left", "right" ]:
		var orientation = ""
		for key in [ side, "both" ]:
			if orientation == "" and _is(tags, "parking:lane:"+key, PARKING_ORIENTATIONS):
				orientation = tags["parking:lane:"+key]
			if orientation == "" and _is(tags, "parking:"+key, [ "lane", "street_side" ]):
				orientation = tags.get("parking:"+key+":orientation", "parallel")
		if orientation != "":
			var on_forward_side = (side == "left") == drive_on_left
			var lane = _lane(PARKING, on_forward_side or sides.oneway)
			lane.orientation = orientation if orientation in PARKING_ORIENTATIONS else "parallel"
			(sides.forward if on_forward_side else sides.backward).append(lane)

static func _add_sidewalks_and_shoulders(sides, tags, drive_on_left):
	var forward = sides.forward
	var backward = sides.backward
	# Sidewalks tagged on a footway don't make sense
	if backward.is_empty() and forward.size() == 1 and forward[0].type in [ SHARED_USE, FOOTWAY, SIDEWALK ]:
		return
	var both = _is(tags, "sidewalk", [ "both" ]) or _is(tags, "sidewalk:both", [ "yes" ])
	var left = both or _is(tags, "sidewalk", [ "left" ]) or _is(tags, "sidewalk:left", [ "yes" ])
	var right = both or _is(tags, "sidewalk", [ "right" ]) or _is(tags, "sidewalk:right", [ "yes" ])
	_add_wide_shoulders(sides, tags)
	if left if drive_on_left else right:
		forward.append(_lane(SIDEWALK, true))
	if right if drive_on_left else left:
		backward.append(_lane(SIDEWALK, false))
	if _is(tags, "highway", [ "living_street" ]) and !left and !right:
		forward.append(_lane(SHOULDER, true))
		if !sides.oneway:
			backward.append(_lane(SHOULDER, false))

# Highways, ramps and narrow one-way roads keep room to pass a stopped car, which isn't part of the original
static func _add_wide_shoulders(sides, tags):
	var highway = tags.get("highway", "")
	var is_fast = highway.trim_suffix("_link") in [ "motorway", "trunk" ]
	var is_narrow = sides.oneway and sides.forward.size() == 1 and highway != "service"
	if sides.driving_lane != DRIVING or !(is_fast or highway.ends_with("_link") or is_narrow):
		return
	var outer = 2.4 if highway == "motorway" else 1.8
	# Reversible roads may only have lanes on one side
	if !sides.forward.is_empty() and sides.forward[-1].type == DRIVING:
		sides.forward.append(_shoulder(true, outer))
	if sides.oneway:
		if !sides.forward.is_empty() and sides.forward[0].type == DRIVING:
			sides.forward.push_front(_shoulder(true, 0.8))
	elif !sides.backward.is_empty() and sides.backward[-1].type == DRIVING:
		sides.backward.append(_shoulder(false, outer))

static func _shoulder(forward: bool, width: float) -> Dictionary:
	var lane = _lane(SHOULDER, forward)
	lane.width = width
	return lane

static func _apply_turns(lanes, value, reverse):
	if value == "":
		return
	var parts = Array(value.split("|"))
	if reverse:
		parts.reverse()
	var applicable = lanes.filter(func(lane): return lane.type == DRIVING or lane.type == BUS)
	if parts.size() == applicable.size():
		for i in range(parts.size()):
			applicable[i].turns = Array(parts[i].split(";")).filter(func(turn): return turn != "" and turn != "none")

static func _apply_width(lanes, tags) -> Array:
	var highway = tags.get("highway", "").trim_suffix("_link")
	for lane in lanes:
		match lane.type:
			DRIVING, BUS, SHARED_LEFT_TURN, CONSTRUCTION:
				if highway in [ "motorway", "trunk" ]:
					lane.width = 3.6
				elif highway in [ "primary", "secondary" ]:
					lane.width = 3.3
				elif highway == "service":
					lane.width = 3.0 if tags.get("service", "") == "parking_aisle" else 2.0
				else:
					lane.width = 3.0
				if tags.get("service", "") == "" and lanes.filter(func(other): return other.type != SHOULDER).size() == 1 and highway != "motorway":
					lane.width = max(lane.width, 3.5)
			PARKING:
				lane.width = { parallel = 2.4, diagonal = 5.0, perpendicular = 5.2 }[lane.orientation]
			BIKING:
				lane.width = 1.5
			BUFFER:
				lane.width = lane.width if lane.width > 0 else 0.9
			SIDEWALK:
				lane.width = 1.8
			SHOULDER:
				lane.width = max(lane.width, 0.5)
			FOOTWAY:
				lane.width = 2.0
			SHARED_USE:
				lane.width = 3.0
			_:
				lane.width = 3.0
	return lanes
