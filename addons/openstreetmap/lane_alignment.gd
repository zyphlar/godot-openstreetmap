extends RefCounted

# Lines up the lanes of the pieces of a road before road_network.gd draws them. Tiles agree about a road as long as they know it for this many meters beyond their border, see MAX_REACH

const Lanes = preload("res://addons/openstreetmap/thirdparty/osm2lanes/lanes.gd")

# Lanes drift back to the mapped line within this many seconds of driving, and within these meters
const DRIFT_TIME = 4.5
const MIN_REACH = 40.0
const MAX_REACH = 120.0
# New lanes open up within this many seconds of driving, and within these meters
const TAPER_TIME = 2.0
const MIN_TAPER = 18.0
const MAX_TAPER = 55.0
# Shorter gaps between two wider parts of a road are mistakes in the map
const GAP_TIME = 3.0
const MIN_GAP = 40.0
const MAX_GAP = 90.0
# Corners of the mapped line get round without moving farther than this, and corners that would move less stay
const MAX_CORNER_SHIFT = 1.0
const MIN_CORNER_SHIFT = 0.03
const MAX_CORNER = 40.0
const MIN_STEP = 2.4
const JUNCTION_SPACE = 15.0

# Joins have both ends of a road that goes on, and the ends of the roads that leave or join it there. Roads get cut where lanes start to open, and the new pieces are added to the list
static func align(joins: Array, pieces: Array, scale: float, drive_on_left: bool):
	_link_all(joins)
	var known = { }
	var filled = [ ]
	for join in joins:
		for end in [ join.a, join.b ]:
			if !known.has(end.piece.serial):
				known[end.piece.serial] = true
				filled.append(_find_gap(end.piece, scale))
	# Every gap looks at the original lanes, because the order of the pieces differs between tiles
	for gap in filled:
		if gap != null:
			_fill(gap, scale, drive_on_left)
	_unlink_all(joins)
	for join in joins:
		join.matches = _match_ends(join, drive_on_left)
	var cuts = { }
	var uses = { }
	for join in joins:
		for end in [ join.a, join.b ]:
			uses[end.piece.serial] = uses.get(end.piece.serial, 0)+1
	var short_joins = joins.filter(func(join): return _needs_room(join, scale))
	for join in short_joins:
		cuts[join.narrow.piece.serial] = cuts.get(join.narrow.piece.serial, 0)+1
	for join in short_joins:
		var piece = join.narrow.piece
		var room = 0.9*piece.get_or_add("full_length", piece.length)/cuts[piece.serial]
		# The corners of an intersection need the original road
		if uses[piece.serial] < 2:
			room = min(room, piece.length-JUNCTION_SPACE*scale)
		var added = _open_earlier(join, pieces, room, scale)
		if added != null:
			joins.append(added)
			for changed in [ join, added ]:
				changed.matches = _match_ends(changed, drive_on_left)
	_link_all(joins)
	for join in joins:
		_spread(join, scale)
	for join in joins:
		for branch in join.branches:
			_lead_to_lane(join, branch, scale)
	for join in joins:
		_open_lanes(join)
	_unlink_all(joins)
	for piece in pieces:
		# Paths keep their corners, because other paths meet them there
		for i in range(1, piece.points.size()-1) if piece.level > 0 else [ ]:
			_round_corner(piece, piece.distances[i], piece.points[i], piece.points[i-1], piece.points[i+1], scale)
	for join in joins:
		for ends in [ [ join.a, join.b ], [ join.b, join.a ] ]:
			var piece = ends[0].piece
			var own = piece.points[1] if ends[0].at_start else piece.points[-2]
			var other = ends[1].piece.points[1] if ends[1].at_start else ends[1].piece.points[-2]
			if ends[0].at_start:
				_round_corner(piece, 0.0, piece.points[0], other, own, scale)
			else:
				_round_corner(piece, piece.length, piece.points[-1], own, other, scale)

static func _link_all(joins):
	for join in joins:
		for end in [ join.a, join.b ]:
			end.piece.get_or_add("links", [ null, null ])
		_link(join.a, join.b)
		_link(join.b, join.a)

# Pieces that know each other can't be copied, compared or stored
static func _unlink_all(joins):
	for join in joins:
		join.a.piece.erase("links")
		join.b.piece.erase("links")

static func _link(end, other):
	end.piece.links[0 if end.at_start else 1] = other

static func _opening_length(piece, scale: float) -> float:
	return clamp(TAPER_TIME*piece.speed, MIN_TAPER, MAX_TAPER)*scale

# Tells whether lanes have to open before a short wide road starts
static func _needs_room(join, scale: float) -> bool:
	var wide = join.wide.piece
	var narrow = join.narrow.piece
	return join.branches.is_empty() and wide.lanes.size() > narrow.lanes.size() and wide.length < 2.0*_opening_length(wide, scale) and narrow.is_bridge == wide.is_bridge and narrow.is_tunnel == wide.is_tunnel

# Cuts the narrow road before a short wide one, and gives the last part the lanes that open there. Returns the join between both parts or null
static func _open_earlier(join, pieces: Array, room: float, scale: float):
	var wide = join.wide.piece
	var end = join.narrow
	var piece = end.piece
	var length = min(_opening_length(wide, scale), room)
	if length < 0.6*min(wide.length, MIN_TAPER*scale):
		return null
	var part = _cut_off(piece, end.at_start, length)
	part.serial = pieces.size()
	pieces.append(part)
	part.lanes = (_turned(wide.lanes) if join.is_turned else wide.lanes).map(func(lane): return lane.duplicate())
	part.base_bounds = _mirrored(wide.base_bounds) if join.is_turned else wide.base_bounds.duplicate()
	part.roadway = _roadway(part.lanes)
	part.marked = piece.marked or (piece.painted and wide.marked)
	for i in range(2):
		part.curbs[i] = part.curbs[i] or wide.curbs[1-i if join.is_turned else i]
	end.piece = part
	return { a = { piece = piece, at_start = end.at_start }, b = { piece = part, at_start = !end.at_start }, branches = [ ] }

# Shortens a piece at one end and returns the part that came off
static func _cut_off(piece, at_start: bool, length: float) -> Dictionary:
	var part = piece.duplicate(true)
	var s = length if at_start else piece.length-length
	var i = clampi(piece.distances.bsearch(s)-1, 0, piece.distances.size()-2)
	var point = piece.points[i].lerp(piece.points[i+1], inverse_lerp(piece.distances[i], piece.distances[i+1], s))
	# Every tile gives the new point the same name
	var ref = "%s cut %d" % [ piece.refs[0 if at_start else -1], int(at_start) ]
	for half in [ piece, part ]:
		var is_first = is_same(half, part) == at_start
		half.refs = half.refs.slice(0, i+1)+[ ref ] if is_first else [ ref ]+half.refs.slice(i+1)
		half.points = half.points.slice(0, i+1) if is_first else half.points.slice(i+1)
		var distances = half.distances.slice(0, i+1) if is_first else half.distances.slice(i+1)
		if is_first:
			half.points.append(point)
			distances.append(s)
			half.end_tangent = null
			half.is_merge[1] = false
			half.is_junction[1] = false
			half.end_cut = 0.0
		else:
			half.points.insert(0, point)
			distances.insert(0, s)
			for j in range(distances.size()):
				distances[j] -= s
			half.elevation_offset += s
			half.start_tangent = null
			half.is_merge[0] = false
			half.is_junction[0] = false
			half.start_cut = 0.0
		half.distances = distances
		half.length = distances[-1]
		half.mark_end = half.length
		half.nodes = [ [ 0.0, half.refs[0] ], [ half.length, half.refs[-1] ] ]
	return part

static func _round_corner(piece, s: float, corner: Vector2, before: Vector2, after: Vector2, scale: float):
	var from = corner.direction_to(before)
	var to = corner.direction_to(after)
	var bend = 0.25*(from+to).length()
	if bend < 0.0001:
		return
	var reach = min(0.5*corner.distance_to(before), 0.5*corner.distance_to(after), MAX_CORNER*scale, MAX_CORNER_SHIFT*scale/bend)
	if reach*bend > MIN_CORNER_SHIFT*scale:
		piece.curves.append({ s = s, reach = reach, from = corner+reach*from, corner = corner, to = corner+reach*to })

# Returns the place on a round corner with the direction to its right, or null on straight parts
static func curve_at(piece: Dictionary, s: float):
	for curve in piece.curves:
		var t = 0.5+0.5*(s-curve.s)/curve.reach
		if t > 0 and t < 1:
			var along = (curve.corner-curve.from).lerp(curve.to-curve.corner, t).normalized()
			return [ curve.from.lerp(curve.corner, t).lerp(curve.corner.lerp(curve.to, t), t), Vector2(-along.y, along.x) ]
	return null

# Returns how far the lanes lie to the right of the mapped line
static func shift_at(piece: Dictionary, s: float) -> float:
	var result = 0.0
	for shift in piece.shifts:
		result += shift.amount*(1.0-smoothstep(0.0, shift.reach, abs(s-shift.from)))
	return result

static func taper_length(piece: Dictionary, scale: float) -> float:
	var room = 0.5 if piece.start_bounds != null and piece.end_bounds != null else 1.0
	return min(_opening_length(piece, scale), room*piece.length)

# Lists the places along a piece where its lanes bend
static func stations(piece: Dictionary, scale: float) -> Array:
	var result = [ ]
	for shift in piece.shifts:
		for step in range(1, 6):
			for side in [ -1, 1 ]:
				var s = shift.from+side*shift.reach*step/5
				if s > 0 and s < piece.length:
					result.append(s)
	var bends = [ ]
	for curve in piece.curves:
		# Every part of the curve turns by up to four degrees
		var steps = clampi(ceili(rad_to_deg(abs((curve.corner-curve.from).angle_to(curve.to-curve.corner)))/4.0), 2, 8)
		for step in range(steps+1):
			var s = curve.s+curve.reach*(2.0*step/steps-1.0)
			if s > 0 and s < piece.length:
				bends.append(s)
	var taper = taper_length(piece, scale)
	for step in range(1, 7):
		if piece.start_bounds != null:
			result.append(taper*step/6)
		if piece.end_bounds != null:
			result.append(piece.length-taper*step/6)
	# Bends look round enough with a few places that keep some distance
	result.sort()
	var fixed = Array(piece.distances)+bends
	fixed.sort()
	var kept = [ ]
	for s in result:
		var next = fixed.bsearch(s)
		var room = min(s-fixed[next-1] if next > 0 else INF, fixed[next]-s if next < fixed.size() else INF)
		if room > 0.5*MIN_STEP*scale and (kept.is_empty() or s-kept[-1] > MIN_STEP*scale):
			kept.append(s)
	return bends+kept

# Mirrors lanes for a road that runs the other way
static func _turned(lanes: Array) -> Array:
	lanes = lanes.map(func(lane): return lane.merged({ forward = !lane.forward }, true))
	lanes.reverse()
	return lanes

static func _mirrored(bounds: PackedFloat32Array) -> PackedFloat32Array:
	var result = PackedFloat32Array()
	for i in range(bounds.size()-1, -1, -1):
		result.append(-bounds[i])
	return result

# Returns the lanes as somebody sees them who drives away from this end
static func _lanes_from(end) -> Array:
	return end.piece.lanes if end.at_start else _turned(end.piece.lanes)

static func _key(lane) -> int:
	return 2*lane.type+int(lane.forward)

static func _keys(lanes: Array) -> Array:
	return lanes.map(_key)

# Follows the road beyond an end of a piece while its lanes stay the same, and returns the first end that differs with the pieces before it
static func _next_different(piece, side: int, limit: float):
	var keys = _keys(piece.lanes if side == 1 else _turned(piece.lanes))
	var length = 0.0
	var pieces = [ ]
	var next = piece.links[side]
	while next != null and pieces.size() < 20:
		if _keys(_lanes_from(next)) != keys:
			return { end = next, length = length, pieces = pieces }
		length += next.piece.length
		if length > limit:
			return null
		pieces.append(next.piece)
		next = next.piece.links[1 if next.at_start else 0]
	return null

static func _find_gap(piece, scale: float):
	var limit = clamp(GAP_TIME*piece.speed, MIN_GAP, MAX_GAP)*scale
	if piece.length > limit or piece.is_bridge or piece.is_tunnel:
		return null
	var before = _next_different(piece, 0, limit)
	var after = _next_different(piece, 1, limit)
	if before == null or after == null or piece.length+before.length+after.length > limit:
		return null
	var first = _turned(_lanes_from(before.end))
	var last = _lanes_from(after.end)
	var shared = _shared_lanes(first, last)
	if shared.size() <= piece.lanes.size() or _shared_lanes(shared, piece.lanes).size() < piece.lanes.size():
		return null
	return { piece = piece, lanes = shared, marked = before.end.piece.marked and after.end.piece.marked, curbs = range(2).map(func(i): return before.end.piece.curbs[i if !before.end.at_start else 1-i]) }

# Shared turn lanes may stand for a lane of either direction
static func _is_alike(a, b) -> bool:
	if a.type != b.type and Lanes.SHARED_LEFT_TURN in [ a.type, b.type ]:
		return Lanes.DRIVING in [ a.type, b.type ]
	return _key(a) == _key(b)

# Returns the longest list of lanes that both roads have in the same order
static func _shared_lanes(a: Array, b: Array) -> Array:
	var best = [ ]
	for i in range(a.size()+1):
		var row = [ ]
		for j in range(b.size()+1):
			row.append([ ])
			if i > 0 and j > 0:
				if _is_alike(a[i-1], b[j-1]):
					row[j] = best[i-1][j-1]+[ a[i-1] ]
				else:
					row[j] = best[i-1][j] if best[i-1][j].size() >= row[j-1].size() else row[j-1]
		best.append(row)
	return best[-1][-1]

static func _fill(gap, scale: float, drive_on_left: bool):
	var piece = gap.piece
	var old = piece.lanes
	var old_bounds = piece.base_bounds
	var lanes = gap.lanes.map(func(lane): return lane.duplicate())
	var bounds = PackedFloat32Array([ 0.0 ])
	for lane in lanes:
		bounds.append(bounds[-1]+lane.width*scale)
	# The old lanes stay where they were
	var matches = match_lanes(lanes, old, 0.0, drive_on_left)
	var shift = _offset(lanes, bounds, old_bounds, matches)
	for i in range(lanes.size()):
		if matches[i] >= 0:
			lanes[i].turns = old[matches[i]].turns
	for i in range(bounds.size()):
		bounds[i] -= shift
	piece.lanes = lanes
	piece.base_bounds = bounds
	piece.roadway = _roadway(lanes)
	piece.marked = piece.marked or (piece.painted and gap.marked)
	for i in range(2):
		piece.curbs[i] = piece.curbs[i] or gap.curbs[i]

static func _roadway(lanes: Array) -> Vector2i:
	var first = 0
	var last = lanes.size()
	while first < last-1 and lanes[first].type == Lanes.SIDEWALK:
		first += 1
	while last-1 > first and lanes[last-1].type == Lanes.SIDEWALK:
		last -= 1
	return Vector2i(first, last)

# Finds which lanes of the wider piece continue lanes of the narrower one, and keeps the lanes of the narrower one in the direction of the wider one
static func _match_ends(join, drive_on_left: bool) -> PackedInt32Array:
	var wide = join.a
	var narrow = join.b
	if narrow.piece.lanes.size() > wide.piece.lanes.size() or (narrow.piece.lanes.size() == wide.piece.lanes.size() and narrow.piece.length > wide.piece.length):
		wide = join.b
		narrow = join.a
	join.wide = wide
	join.narrow = narrow
	join.is_turned = wide.at_start == narrow.at_start
	join.lanes = _turned(narrow.piece.lanes) if join.is_turned else narrow.piece.lanes
	join.bounds = _mirrored(narrow.piece.base_bounds) if join.is_turned else narrow.piece.base_bounds
	# Extra lanes belong to the side where another road leaves or joins
	var side = 0.0
	var along = _outward(wide)*(1.0 if wide.at_start else -1.0)
	for branch in join.branches:
		var out = _outward(branch)
		side += signf(along.cross(out))
	return match_lanes(wide.piece.lanes, join.lanes, signf(side), drive_on_left)

static func _outward(end) -> Vector2:
	var points = end.piece.points
	return (points[1]-points[0]).normalized() if end.at_start else (points[-2]-points[-1]).normalized()

# Tells for every wide lane which narrow lane it continues, or -1. Extra lanes open on the right with side 1 and on the left with -1
static func match_lanes(wide: Array, narrow: Array, side: float, drive_on_left: bool) -> PackedInt32Array:
	var wide_ranks = _ranks(wide, side, drive_on_left)
	var narrow_ranks = _ranks(narrow, side, drive_on_left)
	# Every score is the best total for the lanes to the right
	var scores = [ ]
	for i in range(wide.size()+1):
		var row = [ ]
		row.resize(narrow.size()+1)
		row.fill(0)
		scores.append(row)
	var values = [ ]
	for i in range(wide.size()):
		values.append(range(narrow.size()).map(func(j): return _similarity(wide[i], narrow[j], side)*10+(1 if wide_ranks[i] == narrow_ranks[j] else 0)))
	for i in range(wide.size()-1, -1, -1):
		for j in range(narrow.size()-1, -1, -1):
			scores[i][j] = max(scores[i+1][j], scores[i][j+1], scores[i+1][j+1]+(values[i][j] if values[i][j] >= 10 else 0))
	var matches = PackedInt32Array()
	var j = 0
	for i in range(wide.size()):
		matches.append(-1)
		while j < narrow.size() and scores[i][j] == scores[i][j+1] and scores[i][j] > scores[i+1][j]:
			j += 1
		if j < narrow.size() and values[i][j] >= 10 and scores[i][j] == scores[i+1][j+1]+values[i][j]:
			matches[i] = j
			j += 1
	return matches

# Counts the lanes for cars from the side that stays the same, which is the center line of roads for both directions
static func _ranks(lanes: Array, side: float, drive_on_left: bool) -> Array:
	var ranks = lanes.map(func(_lane): return -1)
	var driving = range(lanes.size()).filter(func(i): return lanes[i].type in [ Lanes.DRIVING, Lanes.BUS ])
	var is_oneway = driving.all(func(i): return lanes[i].forward) or driving.all(func(i): return !lanes[i].forward)
	var groups = [ [ driving, side < 0 or (side == 0 and drive_on_left) ] ]
	if !is_oneway and side == 0:
		groups = [ true, false ].map(func(forward): return [ driving.filter(func(i): return lanes[i].forward == forward), forward == drive_on_left ])
	for group in groups:
		if group[1]:
			group[0].reverse()
		for i in range(group[0].size()):
			ranks[group[0][i]] = i
	return ranks

static func _similarity(a, b, side: float) -> int:
	if Lanes.is_roadway(a) != Lanes.is_roadway(b):
		return 0
	if a.type != b.type:
		if a.type == Lanes.SHOULDER or b.type == Lanes.SHOULDER:
			return 0
		return 1 if a.forward == b.forward and Lanes.PARKING != a.type and Lanes.PARKING != b.type else 0
	# Two-way streets keep their place where they become one-way
	if a.forward != b.forward:
		return 1 if a.type == Lanes.DRIVING else 0
	# New turn lanes open up beside the lanes that go through, and lanes that only lead to a ramp end there
	if a.turns.is_empty() or a.turns.has("through") or a.turns.has("none"):
		return 4
	if side != 0 and a.turns.any(func(turn): return turn.contains("left" if side > 0 else "right")):
		return 4
	return 3

# Returns how far the wide lanes lie to the right of the lanes that they continue
static func _offset(wide: Array, wide_bounds, narrow_bounds, matches) -> float:
	var sum = 0.0
	var count = 0
	for i in range(wide.size()):
		if matches[i] >= 0 and wide[i].type in [ Lanes.DRIVING, Lanes.BUS, Lanes.SHARED_LEFT_TURN ]:
			sum += 0.5*(wide_bounds[i]+wide_bounds[i+1]-narrow_bounds[matches[i]]-narrow_bounds[matches[i]+1])
			count += 1
	return sum/count if count > 0 else 0.0

# Lets both pieces of a join and those behind them drift toward each other
static func _spread(join, scale: float):
	var offset = _offset(join.wide.piece.lanes, join.wide.piece.base_bounds, join.bounds, join.matches)
	if abs(offset) < 0.01*scale:
		return
	var reach = clamp(DRIFT_TIME*max(join.wide.piece.speed, join.narrow.piece.speed), MIN_REACH, MAX_REACH)*scale
	_shift_from(join.wide, -0.5*offset, reach)
	_shift_from(join.narrow, 0.5*offset*(-1.0 if join.is_turned else 1.0), reach)

# Moves the lanes to the right at the end of a piece, and less and less with the distance from there
static func _shift_from(end, amount: float, reach: float):
	var distance = 0.0
	var steps = 0
	while end != null and distance < reach and steps < 60:
		var piece = end.piece
		piece.shifts.append({ from = -distance if end.at_start else piece.length+distance, amount = amount, reach = reach })
		distance += piece.length
		var next = piece.links[1 if end.at_start else 0] if piece.has("links") else null
		# Pieces that run the other way see the shift on their other side
		if next != null and next.at_start != end.at_start:
			amount = -amount
		end = next
		steps += 1

# Ramps are mapped up to the middle of a highway, and their lanes really start or end beside its outer lanes
static func _lead_to_lane(join, branch, scale: float):
	var ramp = branch.piece
	var others = [ join.a, join.b ].filter(func(end): return end.at_start != branch.at_start)
	if others.size() != 1 or !ramp.oneway or !others[0].piece.oneway:
		return
	var road = others[0].piece
	var own = _driving_lanes(ramp.lanes)
	var lanes = _driving_lanes(road.lanes)
	if own.is_empty() or own.size() >= lanes.size():
		return
	var along = _outward(others[0])*(1.0 if others[0].at_start else -1.0)
	lanes = lanes.slice(-own.size()) if along.cross(_outward(branch)) > 0 else lanes.slice(0, own.size())
	var target = 0.5*(road.base_bounds[lanes[0]]+road.base_bounds[lanes[-1]+1])+shift_at(road, 0.0 if others[0].at_start else road.length)
	var amount = target-0.5*(ramp.base_bounds[own[0]]+ramp.base_bounds[own[-1]+1])-shift_at(ramp, 0.0 if branch.at_start else ramp.length)
	_shift_from(branch, amount, clamp(DRIFT_TIME*ramp.speed, MIN_REACH, MAX_REACH)*scale)
	branch.lanes_at_join = own.size()

static func _driving_lanes(lanes: Array) -> Array:
	return range(lanes.size()).filter(func(i): return lanes[i].type in [ Lanes.DRIVING, Lanes.BUS ])

# Tells the wider piece where its lanes start or end, and lanes without a counterpart have no width there
static func _open_lanes(join):
	var wide = join.wide
	var narrow = join.narrow
	var missing = _driving_lanes(wide.piece.lanes).filter(func(i): return join.matches[i] == -1).size()
	# A ramp brings these lanes along, and they don't need to open
	if missing > 0 and join.branches.any(func(branch): return branch.at_start != wide.at_start and branch.get("lanes_at_join", 0) >= missing):
		return
	var narrow_shift = shift_at(narrow.piece, 0.0 if narrow.at_start else narrow.piece.length)*(-1.0 if join.is_turned else 1.0)
	var move = narrow_shift-shift_at(wide.piece, 0.0 if wide.at_start else wide.piece.length)
	var bounds = PackedFloat32Array(Array(join.bounds).map(func(bound): return bound+move))
	wide.piece["start_bounds" if wide.at_start else "end_bounds"] = _bounds_from(wide.piece.lanes, wide.piece.base_bounds, join.matches, join.lanes, bounds)

# Both curbs meet the ones of the narrow road, and lanes without a counterpart share the space that its other lanes leave
static func _bounds_from(wide: Array, base: PackedFloat32Array, matches: PackedInt32Array, narrow: Array, bounds: PackedFloat32Array) -> PackedFloat32Array:
	var known = { 0: bounds[0], wide.size(): bounds[-1] }
	var own = _roadway(wide)
	var other = _roadway(narrow)
	known[own.x] = bounds[other.x]
	known[own.y] = bounds[other.y]
	for i in range(matches.size()):
		if matches[i] >= 0:
			known[i] = bounds[matches[i]]
			known[i+1] = bounds[matches[i]+1]
	var result = PackedFloat32Array()
	var last = 0
	for i in range(wide.size()+1):
		if known.has(i):
			for j in range(result.size(), i):
				result.append(lerp(known[last], known[i], inverse_lerp(base[last], base[i], base[j])))
			result.append(known[i])
			last = i
	return result
