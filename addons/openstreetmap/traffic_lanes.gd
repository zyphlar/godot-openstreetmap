extends RefCounted

# Turns the road network of a tile into lines that cars, cyclists and pedestrians follow

const VehiclePlaces = preload("res://addons/openstreetmap/vehicle_places.gd")
const Network = preload("res://addons/openstreetmap/road_network.gd")
const Lanes = preload("res://addons/openstreetmap/thirdparty/osm2lanes/lanes.gd")
const Railways = preload("res://addons/openstreetmap/railways.gd")

# Every lane has the users that may follow it as a combination of these
enum { CAR = 1, CYCLIST = 2, PEDESTRIAN = 4 }

# Trains take these tracks when no main track goes on
const LINKS = [ "siding", "crossover" ]

# Shorter lanes are left out, in meters
const MIN_LENGTH = 0.5
# Two points of a lane are at least this far apart, in units
const MIN_STEP = 0.05
# Keeps feet and wheels on top of the drawn surface
const LIFT = 0.03
# Lanes that continue in the next tile are found by the cell of their first point
const CELL = 6.0

# Points on hills are this many units apart
const GROUND_STEP = 6.0

# Returns the lanes, those that begin at every OSM node, those that begin at the tile border, and the total length for each kind of user
static func build(network: Dictionary) -> Dictionary:
	var result = { lanes = [ ], starts = { }, borders = { }, lengths = { CAR: 0.0, CYCLIST: 0.0, PEDESTRIAN: 0.0 }, scale = network.scale, drive_on_left = network.drive_on_left }
	for index in range(network.pieces.size()):
		var piece = network.pieces[index]
		if piece.level == Network.PATH:
			_add_path(result, piece, index)
		elif piece.level == Network.ROAD:
			_add_road(result, piece, index)
	return result

# Returns the tracks of a tile for trains, and those that begin or end in every cell
static func build_rails(network: Dictionary) -> Dictionary:
	var result = { rails = [ ], ends = { }, scale = network.scale, crossings = { } }
	for piece in network.pieces if !network.tracks.is_empty() else [ ]:
		for halt in piece.halts:
			for ref in halt.get("tracks", [ ]):
				result.crossings[ref] = true
	for track in network.tracks:
		_add_rail(result, track)
	result.erase("crossings")
	return result

# Adds the parts of a track between two switches that belong to this tile
static func _add_rail(result, track):
	var is_in_street = range(track.embedded.size()).map(func(i): return Railways.is_in_street(track, i, result.scale))
	for n in range(track.nodes.size()-1):
		var from = track.nodes[n][0]
		var to = track.nodes[n+1][0]
		var run = PackedVector3Array()
		var run_start = 0.0
		for i in range(track.visible.size()):
			var is_inside = track.s[i+1] > from+0.01 and track.s[i] < to-0.01
			var is_part = is_inside and track.visible[i] == 1
			if is_part:
				if run.is_empty():
					run_start = track.s[i]
					run.append(_rail_point(track, i, 0.0, is_in_street[i], result.scale))
				var steps = 1 if track.get("terrain") == null else ceili((track.s[i+1]-track.s[i])/GROUND_STEP)
				for step in range(1, steps+1):
					run.append(_rail_point(track, i, float(step)/steps, is_in_street[i], result.scale))
			if !run.is_empty() and (!is_part or i == track.visible.size()-1):
				_finish_rail(result, track, run, run_start, is_in_street)
				run = PackedVector3Array()

static func _rail_point(track, i, t, is_in_street, scale) -> Vector3:
	var p = track.positions[i].lerp(track.positions[i+1], t)
	var ground = track.terrain.ground_at(p)+Network.slant_at(track, i, t, p) if track.get("terrain") != null else 0.0
	return Vector3(p.x, ground+lerp(track.heights[i], track.heights[i+1], t)+(Railways.STREET_RAIL_TOP if is_in_street else Railways.RAIL_TOP)*scale, p.y)

static func _finish_rail(result, track, run, run_start, is_in_street):
	var lengths = lengths_of(run)
	if lengths[-1] < 0.05:
		return
	var nodes = [ ]
	for node in track.shared_nodes:
		# Streets only close for a train where they have a crossing
		if node[0] > run_start-0.01 and node[0] < run_start+lengths[-1]+0.01 and result.crossings.has(node[1]):
			nodes.append([ node[0]-run_start, node[1] ])
	var middle = clampi(track.s.bsearch(run_start+0.5*lengths[-1])-1, 0, track.embedded.size()-1)
	var rail = { points = run, lengths = lengths, nodes = nodes, number = track.get("number", ""), next_stations = track.get("next_stations", [ [ ], [ ] ]), speed = track.speed, kind = track.kind, is_main = track.is_main, is_link = track.service in LINKS and !VehiclePlaces.may_have_train(track), in_street = is_in_street[middle], id = hash([ run[0], run[-1], track.nodes[0][1], track.nodes[-1][1] ]) }
	result.rails.append(rail)
	for at_start in [ true, false ]:
		var cell = cell_of(run[0 if at_start else -1])
		if !result.ends.has(cell):
			result.ends[cell] = [ ]
		result.ends[cell].append([ rail, at_start ])

static func _add_road(result, piece, index):
	var driving = range(piece.lanes.size()).filter(func(i): return piece.lanes[i].type in [ Lanes.DRIVING, Lanes.BUS ])
	var from = piece.start_cut
	var to = piece.length-piece.end_cut
	for i in range(piece.lanes.size()):
		var lane = piece.lanes[i]
		var users = 0
		if lane.type == Lanes.DRIVING:
			users = CAR if piece.busy or piece.edge_lines else CAR | CYCLIST
		elif lane.type == Lanes.BIKING:
			users = CYCLIST
		elif lane.type == Lanes.SIDEWALK:
			users = PEDESTRIAN
		else:
			continue
		var same = driving.filter(func(j): return piece.lanes[j].forward == lane.forward)
		var is_first = !(i in same) or i == (same[0] if lane.forward else same[-1])
		var is_last = !(i in same) or i == (same[-1] if lane.forward else same[0])
		for forward in [ true, false ] if users == PEDESTRIAN else [ lane.forward ]:
			_add_lane(result, piece, index, [ from, piece.nodes[0][1] ], [ to, piece.nodes[-1][1] ], i, 0.5, forward, users, { turns = lane.turns, may_turn_left = is_first, may_turn_right = is_last })

static func _add_path(result, piece, index):
	var users = PEDESTRIAN | (CYCLIST if piece.is_cycleway and !piece.is_steps else 0)
	for n in range(piece.nodes.size()-1):
		var from = piece.nodes[n]
		var to = piece.nodes[n+1]
		if from[0] >= to[0]:
			continue
		for i in range(piece.lanes.size()):
			var lane = piece.lanes[i]
			if lane.type == Lanes.BIKING:
				_add_lane(result, piece, index, from, to, i, 0.5, lane.forward, CYCLIST, { })
				continue
			for forward in [ true, false ]:
				# People and bikes keep to their side when there is room
				var side = 0.5 if piece.lanes[i].width < 2.0 else 0.7 if forward != result.drive_on_left else 0.3
				_add_lane(result, piece, index, from, to, i, side, forward, users, { })

# Adds a lane for every part of a piece between two nodes that belongs to this tile, and side is where people move between the edges of the lane
static func _add_lane(result, piece, index, first, second, column, side, forward, users, options):
	var from = first[0]
	var to = second[0]
	var run = PackedVector3Array()
	var run_start = 0.0
	var last = piece.s.size()-1
	for i in range(last+1):
		if i > 0 and piece.visible[i-1] == 1 and piece.s[i] > from and piece.s[i-1] < to:
			var begin = max(from, piece.s[i-1])
			var end = min(to, piece.s[i])
			if run.is_empty():
				run_start = begin
				run.append(_point(piece, i-1, begin, column, side))
			# Lanes on the ground follow its bends
			var steps = 1 if piece.get("terrain") == null else ceili((end-begin)/GROUND_STEP)
			for step in range(1, steps+1):
				run.append(_point(piece, i-1, lerp(begin, end, float(step)/steps), column, side))
		if !run.is_empty() and (i == last or piece.visible[i] == 0 or piece.s[i] >= to):
			_finish_lane(result, piece, index, run, run_start, min(to, piece.s[i]), first, second, forward, users, options)
			run = PackedVector3Array()

static func _point(piece, i, s, column, side) -> Vector3:
	var t = clamp(inverse_lerp(piece.s[i], piece.s[i+1], s), 0.0, 1.0)
	var offset = lerp(lerp(piece.bounds[i][column], piece.bounds[i][column+1], side), lerp(piece.bounds[i+1][column], piece.bounds[i+1][column+1], side), t)
	var p = piece.positions[i].lerp(piece.positions[i+1], t)+offset*piece.offsets[i].lerp(piece.offsets[i+1], t)
	var ground = piece.terrain.ground_at(p)+Network.slant_at(piece, i, t, p) if piece.get("terrain") != null else 0.0
	return Vector3(p.x, ground+LIFT+lerp(piece.heights[i]+offset*piece.tilts[i], piece.heights[i+1]+offset*piece.tilts[i+1], t), p.y)

static func _finish_lane(result, piece, index, run, run_start, run_end, from_node, to_node, forward, users, options):
	run = without_doubles(run)
	if !forward:
		run.reverse()
	var lengths = lengths_of(run)
	if lengths[-1] < MIN_LENGTH*result.scale:
		return
	var first = from_node[1] if run_start-from_node[0] < 0.01 else null
	var last = to_node[1] if to_node[0]-run_end < 0.01 else null
	var column_width = piece.lanes.reduce(func(sum, lane): return max(sum, lane.width), 0.0)
	var lane = {
		points = run, lengths = lengths, users = users, road = hash([ index, piece.positions[0] ]), start = first if forward else last, end = last if forward else first, speed = piece.speed, width = column_width, halts = [ ],
		turns = options.get("turns", [ ]), may_turn_left = options.get("may_turn_left", true), may_turn_right = options.get("may_turn_right", true), crossing = piece.crossing,
	}
	if users & CAR or !piece.halts.is_empty():
		for halt in piece.halts:
			# Bikes and people only wait for trains here
			if halt.forward == forward and (users & CAR or halt.kind == "railway") and halt.position > run_start and halt.position < run_end+0.5:
				lane.halts.append({ at = halt.position-run_start if forward else run_end-halt.position, kind = halt.kind, tracks = halt.get("tracks", [ ]), length = halt.get("length", 0.0), phase = _phase_at(lane, halt.position-run_start if forward else run_end-halt.position) })
		lane.halts.sort_custom(func(a, b): return a.at < b.at)
	if !(users & CAR) and piece.crossing != "" and piece.crossing != "unmarked":
		lane.halts.push_front({ at = 0.0, kind = "traffic_signals" if piece.crossing == "traffic_signals" else "crossing", phase = _phase_at(lane, 0.0) })
	result.lanes.append(lane)
	for user in [ CAR, CYCLIST, PEDESTRIAN ]:
		if users & user:
			result.lengths[user] += lengths[-1]
	if lane.start != null:
		if !result.starts.has(lane.start):
			result.starts[lane.start] = [ ]
		result.starts[lane.start].append(lane)
	else:
		var cell = cell_of(run[0])
		if !result.borders.has(cell):
			result.borders[cell] = [ ]
		result.borders[cell].append(lane)

# Road users read their direction from the first and last two points, and points in the same place have none
static func without_doubles(points: PackedVector3Array) -> PackedVector3Array:
	var result = PackedVector3Array([ points[0] ])
	for i in range(1, points.size()):
		if points[i].distance_to(result[-1]) > MIN_STEP:
			result.append(points[i])
	if result.size() > 1:
		result[-1] = points[-1]
	else:
		result.append(points[-1])
	return result

static func cell_of(p: Vector3) -> Vector2i:
	return Vector2i(floori(p.x/CELL), floori(p.z/CELL))

# Has to match the phase of the lights in the road network
static func _phase_at(lane, distance) -> int:
	var direction = place_at(lane.points, lane.lengths, distance+0.1)-place_at(lane.points, lane.lengths, distance-0.1)
	return 0 if abs(direction.x) > abs(direction.z) else 1

static func lengths_of(points: PackedVector3Array) -> PackedFloat32Array:
	var lengths = PackedFloat32Array([ 0.0 ])
	for i in range(1, points.size()):
		lengths.append(lengths[-1]+points[i].distance_to(points[i-1]))
	return lengths

static func place_at(points: PackedVector3Array, lengths: PackedFloat32Array, distance: float) -> Vector3:
	var i = clampi(lengths.bsearch(distance)-1, 0, points.size()-2)
	return points[i].lerp(points[i+1], clamp((distance-lengths[i])/max(lengths[i+1]-lengths[i], 0.0001), 0.0, 1.0))
