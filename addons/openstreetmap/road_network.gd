extends RefCounted

# Cuts the roads of a tile into pieces and junctions, with offsets that are positive to the right of a piece

const Lanes = preload("res://addons/openstreetmap/thirdparty/osm2lanes/lanes.gd")
const Elevation = preload("res://addons/openstreetmap/elevation.gd")
const Guides = preload("res://addons/openstreetmap/guide_signs.gd")
const AdvanceSigns = preload("res://addons/openstreetmap/advance_signs.gd")
const Surface = preload("res://addons/openstreetmap/road_surface.gd")
const Passages = preload("res://addons/openstreetmap/passages.gd")
const Cuttings = preload("res://addons/openstreetmap/cuttings.gd")
const Garages = preload("res://addons/openstreetmap/garages.gd")
const SmallSigns = preload("res://addons/openstreetmap/small_signs.gd")
const Roofs = preload("res://addons/openstreetmap/thirdparty/osm2world/roofs.gd")
const Structures = preload("res://addons/openstreetmap/bridge_structures.gd")
const Railways = preload("res://addons/openstreetmap/railways.gd")
const LaneAlignment = preload("res://addons/openstreetmap/lane_alignment.gd")
const Walkways = preload("res://addons/openstreetmap/walkways.gd")

enum { PATH, SERVICE, ROAD }

const HIDDEN = [ "proposed", "planned", "razed", "abandoned", "elevator", "corridor", "platform", "bus_stop", "rest_area", "services" ]
const PATHS = [ "footway", "path", "pedestrian", "steps", "cycleway", "bridleway", "track" ]
const MARKED = [ "motorway", "trunk", "primary", "secondary", "tertiary" ]
const LINE_CROSSINGS = [ "lines", "lines:paired", "dashes", "dots", "surface" ]

# These are in meters
const CORNER_RADIUS = 3.5
const MAX_CUT = 25.0
const CROSSING_WIDTH = 3.0
const CURB_WIDTH = 0.2
# Roads that rarely have curbs unless a sidewalk says so
const CURBLESS = [ "motorway", "trunk", "track", "raceway" ]
const CIRCLE_RADIUS = 6.0
# Streets widen into their turning circle over this distance
const CIRCLE_FILLET = 2.5
const SIGN_DISTANCE = 0.6
const NAME_SIGN_DISTANCE = 2.4
const WALK_SIGNAL_DISTANCE = 0.7
# Free space around one-way signs, and signs without it move or stay away
const SIGN_SPACE = 1.5
# Parallel one-way signs that are closer than this share a post
const POST_SPACE = 3.5
const MAX_ARM = 16.0
# Lights without an intersection stand this far behind the place where cars stop
const LIGHT_DISTANCE = 12.0
# Shorter roads between two traffic lights belong to the middle of one large intersection
# At most this many footways lie on top of each other without flickering
const FOOTWAY_ORDERS = 6
const INTERSECTION_SIZE = 40.0
const DRIVEWAY_SIZE = 6.0
# One-way roads that meet another road at a smaller angle are ramps, and the road may bend this much there
const MAX_RAMP_ANGLE = deg_to_rad(38.0)
# Mapped exits often start with a sharp bend in the middle of the freeway
const MAX_LINK_ANGLE = deg_to_rad(60.0)
const MAX_THROUGH_BEND = deg_to_rad(30.0)
# Decks that overlap only lose their walls when they join within this many meters
const JOIN_REACH = 120.0
# Deeper overlaps come from inaccurate maps, and a wall would block a lane
const MAX_SHARED = 3.0
# The corners of a junction may lie this far inside its own roads and still get a wall
const SEAM = 0.75
const DECK_EDGE = 0.3
const DECK_THICKNESS = 0.8
# Decks stay open below when there is at least this much room above a creek
const CREEK_SPACE = 0.2
const PIER_SPACING = 28.0
const PIER_SIZE = 1.4
# Free space between a pier and the roads and paths beside it
const PIER_MARGIN = 1.6
# Paths along a bridge keep this distance between the edges of both decks
const PATH_GAP = 0.1
# Paths that run farther above or below a road may overlap it
const PATH_CLEARANCE = 1.75
# How fast paths may move sideways, as a part of the distance along them
const PATH_SHIFT = 0.12
# Cells of the grid that finds the raised roads at a point
const CELL = 12.0
# Roads beside each other with a difference in height between these need space for a railing, in meters
const MIN_SIDE_STEP = 0.2
const MAX_SIDE_STEP = 5.0
const SIDE_GAP = 0.6
const SIDE_TAPER = 0.08
const MAX_LANE_TRIM = 0.7
# Railings may stand this far inside the edge of a lane
const LANE_MARGIN = 0.3
# Stands for all tiles that a way crosses
const EVERYWHERE = Vector2i.MAX
# Lower ends of a bridge rest on walls, and higher ones on piers
const WALL_HEIGHT = 2.4

const STOP_SIGNS = [ "stop", "US:R1-1", "CA:R1-1", "DE:206" ]

# Units per meter grows with latitude because tiles are drawn at the same size everywhere, and elevations come from elevation.gd
static func build(ways: Array, nodes: Dictionary, node_tags: Dictionary, rect: Rect2, scale: float, drive_on_left: bool, elevations: Dictionary, creeks: Array = [ ], tunnels: Dictionary = { }, buildings: Array = [ ], bridges: Array = [ ], highways: Dictionary = { }, railways: Array = [ ], terrain = null, map_ways: Dictionary = { }) -> Dictionary:
	var network = { tile_size = rect.size.x, scale = scale, drive_on_left = drive_on_left, pieces = [ ], junctions = [ ], areas = [ ], outlines = [ ], signs = [ ], decks = [ ], piers = [ ], beams = [ ], panels = [ ], tracks = [ ] }
	var roads = [ ]
	var crossing_ways = { }
	for way in ways:
		_add_way(network, roads, crossing_ways, way, nodes, scale, drive_on_left, elevations, tunnels, terrain)
	var uses = { }
	for road in roads:
		if road.level != PATH:
			for ref in road.refs:
				if !uses.has(ref):
					uses[ref] = [ ]
				uses[ref].append(road)
	var path_uses = { }
	for road in roads:
		if road.level == PATH:
			for ref in road.refs:
				path_uses[ref] = path_uses.get(ref, 0)+1
	var ends = { }
	var pieces = [ ]
	for road in roads:
		if !road.is_foreign and !road.is_sunken:
			_add_outlines(network.outlines, road, _points(road.refs, nodes))
		var distances = _distances(_points(road.refs, nodes))
		if road.level == PATH:
			pieces.append(_make_piece(road, road.refs, nodes, 0.0))
			_add_nodes(pieces[-1], path_uses, uses)
			continue
		var first = 0
		for i in range(1, road.refs.size()):
			if i == road.refs.size()-1 or _splits(road, uses[road.refs[i]]) or _is_circle(node_tags, road.refs[i]):
				var piece = _make_piece(road, road.refs.slice(first, i+1), nodes, distances[first])
				_add_nodes(piece, { }, { })
				piece.serial = pieces.size()
				pieces.append(piece)
				for at_start in [ true, false ]:
					var ref = piece.refs[0 if at_start else -1]
					if !ends.has(ref):
						ends[ref] = [ ]
					ends[ref].append({ piece = piece, at_start = at_start })
				first = i
	var junctions = { }
	var joins = [ ]
	var splits = [ ]
	for ref in ends:
		_connect(ref, ends[ref], uses[ref], junctions, joins, splits)
	LaneAlignment.align(joins, splits, pieces, scale, drive_on_left)
	for ref in ends:
		if junctions.has(ref):
			_cut_junction(junctions[ref], scale)
		if _is_circle(node_tags, ref):
			_cut_circle(ends[ref], scale)
	var claimed = { }
	for piece in pieces:
		piece.terrain = terrain
		_fit_cuts(piece)
		if piece.level != PATH:
			_add_controls(piece, node_tags, crossing_ways, junctions, ends, claimed, scale)
		_add_stations(piece, rect, scale)
	_trim_sides(pieces, scale)
	var raised = pieces.filter(func(piece): return piece.is_raised)
	_move_paths_aside(pieces, raised, uses, scale)
	Surface.smooth(raised, scale)
	for ref in junctions:
		if rect.has_point(nodes[ref]) and !_is_circle(node_tags, ref):
			network.junctions.append(_junction_shape(nodes[ref], junctions[ref], raised, scale))
	Surface.apply(raised)
	_open_edges(pieces, scale)
	for piece in pieces:
		for control in piece.signs:
			if control.has("junction"):
				# The tile of the intersection knows all of its roads
				if rect.has_point(nodes[control.junction]):
					network.signs.append(_place_far_light(piece, control, ends, uses, junctions, nodes, pieces, scale, drive_on_left))
			elif is_visible_at(piece, control.position):
				if control.kind != "walk_signal":
					network.signs.append(_place_sign(piece, control, scale, drive_on_left))
					continue
				var signal_place = _place_walk_signal(piece, control, scale)
				if !_is_on_road(signal_place.position, pieces, network.junctions, signal_place.height):
					network.signs.append(signal_place)
	for ref in node_tags:
		if !uses.has(ref) and rect.has_point(nodes[ref]):
			_add_roadside_sign(network.signs, node_tags[ref], nodes[ref], pieces, scale, drive_on_left)
	for ref in uses:
		if _is_circle(node_tags, ref) and rect.has_point(nodes[ref]):
			network.junctions.append(_circle_shape(nodes[ref], ends[ref], pieces, scale))
	_add_name_signs(network, junctions, pieces, nodes, rect, scale)
	for ref in junctions:
		if rect.has_point(nodes[ref]):
			_add_one_way_signs(network, junctions[ref], nodes[ref], pieces, scale, drive_on_left)
	_add_guide_signs(network, ends, node_tags, nodes, rect, pieces, raised, scale, highways)
	var is_free = func(position, height): return !_is_on_road(position, pieces, network.junctions, height, 3.0*scale)
	SmallSigns.add_speeds(network.signs, ends, nodes, rect, scale, drive_on_left, is_free)
	SmallSigns.add_bridge_names(network.signs, pieces, rect, scale)
	Garages.build(network, pieces, buildings, rect, scale, terrain)
	network.tunnel_areas = Passages.build(network, pieces, junctions, nodes, buildings, scale, func(piece, i, offset): return height_at(piece, piece.s[i], offset) if piece.is_raised else 0.0, terrain)
	var rails = Railways.make_pieces(railways, nodes, elevations, pieces, rect, scale, terrain, node_tags)
	Passages.open_for_rails(network, rails, buildings, scale, terrain)
	Passages.open_roofs(pieces, buildings, scale, terrain)
	Railways.add_crossings(network, pieces, rails, node_tags, scale, drive_on_left)
	_add_decks(network, pieces+rails, raised+rails.filter(func(piece): return piece.is_raised), creeks, scale, bridges, rect, terrain)
	Walkways.open(network, pieces, scale)
	_open_ground(network, pieces, junctions, nodes, raised, rect, scale, terrain, Garages.add_rooms(network, map_ways, nodes, pieces, rect, scale, terrain))
	_order_footways(pieces, scale)
	for piece in pieces+rails:
		if piece.visible.has(1):
			for key in [ "tiles", "refs", "points", "distances", "vertex_offsets", "start_bounds", "end_bounds", "base_bounds", "shifts", "curves", "serial", "full_length", "is_merge", "is_split", "is_side", "start_tangent", "end_tangent", "elevation", "profile", "area", "guide", "advised", "box", "extra_stations", "terrain" ]:
				piece.erase(key)
			if terrain == null:
				piece.erase("grounds")
			(network.tracks if piece.level == Railways.LEVEL else network.pieces).append(piece)
	return network

# Remembers where a piece meets others, and traffic changes to another road or path there
static func _add_nodes(piece, path_uses, road_uses):
	for i in range(piece.refs.size()):
		if i == 0 or i == piece.refs.size()-1 or path_uses.get(piece.refs[i], 0) > 1:
			# Paths that end on a road stop beside it
			var margin = 0.0
			if piece.crossing == "" and path_uses.get(piece.refs[i], 0) == 1:
				for road in road_uses.get(piece.refs[i], [ ]):
					margin = max(margin, 0.5*(road.bounds[-1]-road.bounds[0]))
			piece.nodes.append([ clamp(piece.distances[i], margin, max(margin, piece.length-margin)), piece.refs[i] ])

static func _is_circle(node_tags, ref) -> bool:
	return node_tags.get(ref, { }).get("highway", "") == "turning_circle"

# Closes the parking lanes of a street before it reaches its turning circle
static func _narrow_end(end):
	var piece = end.piece
	var narrow = PackedFloat32Array([ 0.0 ])
	for i in range(piece.lanes.size()):
		var width = piece.base_bounds[i+1]-piece.base_bounds[i]
		narrow.append(narrow[-1]+(0.0 if piece.lanes[i].type == Lanes.PARKING else width))
	var center = 0.5*(narrow[piece.roadway.x]+narrow[piece.roadway.y])
	for i in range(narrow.size()):
		narrow[i] -= center
	piece["start_bounds" if end.at_start else "end_bounds"] = narrow

# Returns the ends of the streets that lead to a circle, without the driveways
static func _streets(ends) -> Array:
	var top = ends.map(func(end): return end.piece.level).max()
	return ends.filter(func(end): return end.piece.level == top)

static func _circle_radius(streets, scale) -> float:
	var driving = 0.0
	for end in streets:
		var width = 0.0
		for lane in end.piece.lanes:
			if Lanes.is_roadway(lane) and lane.type != Lanes.PARKING:
				width += lane.width
		driving = max(driving, width)
	return max(CIRCLE_RADIUS, 0.5*driving+2.5)*scale

# Ends the streets and driveways where they reach their turning circle
static func _cut_circle(ends, scale):
	var streets = _streets(ends)
	var radius = _circle_radius(streets, scale)
	for end in ends:
		_set_cut(end, radius+(CIRCLE_FILLET*scale if streets.has(end) else 0.0))
	if streets.size() == 1:
		_narrow_end(streets[0])

# The curb and the sidewalk of a turning circle run around it from one street to the next, and leave driveways open
static func _circle_shape(center, ends, pieces, scale) -> Dictionary:
	var streets = _streets(ends)
	var radius = _circle_radius(streets, scale)
	var road = streets[0].piece
	var walk = 0.0
	var has_curb = false
	var arms = [ ]
	for end in streets:
		var piece = end.piece
		var s = piece.start_cut if end.at_start else piece.length-piece.end_cut
		var bounds = [ 0, piece.roadway.x, piece.roadway.y, piece.lanes.size() ].map(func(edge): return edge_at(piece, s, edge))
		if !end.at_start:
			bounds = [ -bounds[3], -bounds[2], -bounds[1], -bounds[0] ]
		walk = max(walk, bounds[1]-bounds[0], bounds[3]-bounds[2])
		has_curb = has_curb or piece.curbs[0] or piece.curbs[1]
		var middle = _end_point(end, 0.0)
		arms.append({ angle = fposmod((middle-center).angle(), TAU), out = -_normal(_end_point(end, 1.0)-middle).normalized(), end = end, left = bounds[1], left_walk = bounds[1]-bounds[0], right = bounds[2], right_walk = bounds[3]-bounds[2] })
	arms.sort_custom(func(a, b): return a.angle < b.angle)
	var outline = PackedVector2Array()
	var corners = [ ]
	for i in range(arms.size()):
		var a = arms[i]
		var b = arms[(i+1)%arms.size()]
		outline.append(_end_point(a.end, a.left))
		var inner = _circle_curve(center, radius, a, b, [ 0.0, 0.0, 0.0 ], scale)
		outline.append_array(inner)
		var driveways = pieces.filter(func(piece): return piece.level == SERVICE and road.level > SERVICE and _box(inner).grow(walk).intersects(_box(piece.positions)))
		for is_curb in [ true, false ]:
			if !has_curb if is_curb else walk <= 0.0:
				continue
			var width = CURB_WIDTH*scale
			var outer = _circle_curve(center, radius, a, b, [ width, width, width ] if is_curb else [ a.right_walk, walk, b.left_walk ], scale)
			var part = { inner = PackedVector2Array(), outer = PackedVector2Array(), curb = is_curb, has_curb = has_curb }
			for j in range(inner.size()):
				if j > 0 and !_is_on_road(0.25*(inner[j]+inner[j-1]+outer[j]+outer[j-1]), driveways, [ ]):
					if part.inner.is_empty():
						part.inner.append(inner[j-1])
						part.outer.append(outer[j-1])
					part.inner.append(inner[j])
					part.outer.append(outer[j])
				elif !part.inner.is_empty():
					corners.append(part)
					part = part.merged({ inner = PackedVector2Array(), outer = PackedVector2Array() }, true)
			if !part.inner.is_empty():
				corners.append(part)
	return { center = center, outline = outline, corners = corners, surface = road.surface, layer = road.layer, is_raised = false, is_tunnel = false, is_covered = false }

# Follows a turning circle from the right side of one street to the left side of the next one, with an extra distance at the start, along the circle and at the end
static func _circle_curve(center, radius, a, b, extra, scale) -> PackedVector2Array:
	var fillets = [ ]
	for is_first in [ true, false ]:
		var arm = a if is_first else b
		var from = _end_point(arm.end, arm.right+extra[0] if is_first else arm.left-extra[2])
		# The edge of the street would meet the circle here without a round corner
		var bare = _end_point(arm.end, arm.right if is_first else arm.left)
		var t = Geometry2D.segment_intersects_circle(bare, bare-2.0*radius*arm.out, center, radius)
		var meeting = bare-2.0*radius*arm.out*t if t >= 0 else center+radius*center.direction_to(bare)
		var angle = (meeting-center).angle()
		var turn = CIRCLE_FILLET*scale/radius*(1.0 if is_first else -1.0)
		var side = _normal(arm.out)*(1.0 if is_first else -1.0)
		fillets.append({ from = from, control = meeting+(extra[0] if is_first else extra[2])*side, to = angle+turn })
	var start = fillets[0].to
	var span = fposmod(fillets[1].to-start, TAU)
	# Streets that are close together leave no room for the circle between them
	if !is_same(a, b) and span > fposmod(b.angle-a.angle, TAU):
		start -= 0.5*(TAU-span)
		span = 0.0
	var reach = radius+extra[1]
	var result = PackedVector2Array()
	for i in range(7):
		result.append(_bend(fillets[0].from, fillets[0].control, center+reach*Vector2.from_angle(start), i/6.0))
	var steps = max(ceili(span/TAU*48), 1)
	for i in range(1, steps):
		result.append(center+reach*Vector2.from_angle(start+span*i/steps))
	for i in range(7):
		result.append(_bend(center+reach*Vector2.from_angle(start+span), fillets[1].control, fillets[1].from, i/6.0))
	return result

static func _bend(from: Vector2, control: Vector2, to: Vector2, t: float) -> Vector2:
	return from.lerp(control, t).lerp(control.lerp(to, t), t)

static func _add_way(network, roads, crossing_ways, way, nodes, scale, drive_on_left, elevations, tunnels, terrain):
	var tags = way.tags
	var highway = tags.get("highway", "")
	if highway in HIDDEN or tags.get("indoor", "no") == "yes" or tags.has("on_platform") or (tags.get("tunnel", "no") == "yes" and !tunnels.has(way.get("id", ""))):
		return
	var refs = [ ]
	for ref in way.refs:
		if refs.is_empty() or nodes[ref].distance_squared_to(nodes[refs[-1]]) > 0.0001:
			refs.append(ref)
	if refs.size() < 2:
		return
	var surface = surface_of(tags, highway)
	if tags.get("area", "no") == "yes":
		if refs[0] == refs[-1] and refs.size() > 3 and !way.get("is_foreign", false):
			network.areas.append({ points = _points(refs.slice(1), nodes), surface = surface })
		return
	if tags.get("footway", tags.get("cycleway", tags.get("path", ""))) == "crossing":
		for ref in refs:
			crossing_ways[ref] = tags
	var elevation = elevations.get(way.get("id", ""))
	var profile = terrain.profiles.get(way.get("id", "")) if terrain != null else null
	if tags.get("oneway", "") == "-1":
		refs.reverse()
		if profile != null:
			var length = profile.distances[-1]
			profile = { distances = PackedFloat32Array(Array(profile.distances).map(func(d): return length-d)), heights = profile.heights.duplicate() }
			profile.distances.reverse()
			profile.heights.reverse()
		if elevation != null:
			var length = elevation.distances[-1]
			elevation = { distances = PackedFloat32Array(Array(elevation.distances).map(func(d): return length-d)), heights = elevation.heights.duplicate(), grounds = elevation.grounds.duplicate(), is_bridge = elevation.is_bridge }
			if elevations[way.id].has("supports"):
				elevation.supports = elevations[way.id].supports.duplicate()
				elevation.is_dug = elevations[way.id].is_dug
			for list in elevation.values():
				if list is PackedFloat32Array:
					list.reverse()
	var lanes = Lanes.parse(tags, drive_on_left)
	var kind = highway.trim_suffix("_link")
	var level = PATH if highway in PATHS else SERVICE if highway == "service" else ROAD
	if level == PATH and tags.get("width", "").is_valid_float() and lanes.size() == 1:
		lanes[0].width = clamp(float(tags.width), 0.5, 12.0)
	var driving = lanes.filter(func(lane): return lane.type in [ Lanes.DRIVING, Lanes.BUS, Lanes.SHARED_LEFT_TURN ]).size()
	var painted = tags.get("lane_markings", "") != "no" and surface != "unpaved"
	var sidewalk = tags.get("sidewalk", "")
	var separate = sidewalk == "separate" or tags.get("sidewalk:both", "") == "separate"
	var has_sidewalk = [ lanes[0].type == Lanes.SIDEWALK, lanes[-1].type == Lanes.SIDEWALK ]
	var has_curb = separate or (level == ROAD and surface != "unpaved" and !(kind in CURBLESS))
	var tiles = tiles_of(way, refs, nodes, network.tile_size)
	roads.append({
		refs = refs,
		is_foreign = way.get("is_foreign", false),
		tiles = tiles,
		level = level,
		guide = Guides.parse(tags) if level == ROAD else null,
		advised = SmallSigns.parse_speed(tags.get("maxspeed:advisory", "")),
		turns = Array(tags.get("turn:lanes:forward", tags.get("turn:lanes", "")).split("|")),
		routes = Array(tags.get("ref", "").split(";", false)).map(func(route): return route.strip_edges()),
		is_roundabout = tags.get("junction", "") in [ "roundabout", "circular" ],
		speed = _speed_of(tags, kind),
		is_steps = highway == "steps",
		is_link = highway.ends_with("_link"),
		is_highway = highway == "motorway" or (highway == "trunk" and "yes" in [ tags.get("expressway", ""), tags.get("motorroad", "") ]),
		crossing = tags.get("crossing", "unmarked") if tags.get("footway", tags.get("cycleway", tags.get("path", ""))) == "crossing" else "",
		is_cycleway = highway == "cycleway" or (level == PATH and tags.get("bicycle", "") == "designated"),
		name = tags.get("name", ""),
		layer = clampi(int(tags.get("layer", "0")), 0, 5) if elevation == null else 0,
		elevation = elevation,
		profile = profile,
		is_raised = elevation != null,
		is_bridge = elevation != null and elevation.is_bridge,
		is_tunnel = tunnels.has(way.get("id", "")),
		is_sunken = tunnels.get(way.get("id", ""), 0.0) > 0,
		is_passage = Passages.is_passage(tags), is_in_hall = tags.has("hall"),
		surface = surface,
		lanes = lanes,
		bounds = lane_bounds(lanes, tags, scale, drive_on_left),
		painted = painted,
		marked = painted and level == ROAD and (kind in MARKED or driving > 2 or tags.get("lane_markings", "") == "yes"),
		busy = kind in [ "trunk", "primary", "secondary" ] or driving > 2,
		edge_lines = kind in [ "motorway", "trunk" ],
		oneway = driving > 0 and lanes.all(func(lane): return lane.forward),
		curbs = [ has_curb or has_sidewalk[0] or tags.get("sidewalk:left", "") == "separate", has_curb or has_sidewalk[1] or tags.get("sidewalk:right", "") == "separate" ],
	})

# Returns how fast people usually drive in meters per second
static func _speed_of(tags, kind) -> float:
	var limit = tags.get("maxspeed", "")
	var factor = 0.447 if limit.ends_with("mph") else 1.0/3.6
	limit = limit.trim_suffix("mph").strip_edges()
	if limit.is_valid_float():
		return clamp(float(limit)*factor, 2.0, 36.0)
	return { "motorway": 27.0, "trunk": 22.0, "primary": 15.0, "secondary": 14.0, "tertiary": 13.0, "service": 5.0, "living_street": 4.0 }.get(kind, 10.0)

static func surface_of(tags, highway) -> String:
	var surface = tags.get("surface", "")
	# The road covers most of a crossing, and only the ramps at its ends stay visible
	if tags.get("footway", "") == "crossing":
		return "concrete"
	if surface.begins_with("concrete"):
		return "concrete"
	if surface in [ "paving_stones", "sett", "cobblestone", "unhewn_cobblestone", "bricks", "brick" ]:
		return "paving"
	# Drawbridges often have a steel grid
	if surface in [ "asphalt", "paved", "chipseal", "metal", "metal_grid" ]:
		return "asphalt"
	if surface != "" or highway in [ "track", "bridleway", "path" ]:
		return "unpaved"
	return "concrete" if highway in [ "footway", "pedestrian", "steps" ] else "asphalt"

# Returns the edges of the lanes from left to right, with the OSM way at zero
static func lane_bounds(lanes: Array, tags: Dictionary, scale: float, drive_on_left: bool) -> PackedFloat32Array:
	var bounds = PackedFloat32Array([ 0.0 ])
	for lane in lanes:
		bounds.append(bounds[-1]+lane.width*scale)
	# Mapped lines follow the middle of the lanes, and shoulders don't move it
	var travel = _travel_range({ lanes = lanes, roadway = roadway_range(lanes) })
	var center = 0.5*(bounds[travel.x]+bounds[travel.y])
	for key in [ "placement", "placement:forward", "placement:backward" ]:
		var parts = tags.get(key, "").split(":")
		if parts.size() != 2 or !parts[1].is_valid_int():
			continue
		var backward = key == "placement:backward"
		var order = [ ]
		for i in range(lanes.size()):
			if lanes[i].forward != backward and lanes[i].type in [ Lanes.DRIVING, Lanes.BUS ]:
				order.append(i)
		if backward:
			order.reverse()
		var n = int(parts[1])-1
		if n < 0 or n >= order.size():
			continue
		var left = bounds[order[n]+(1 if backward else 0)]
		var right = bounds[order[n]+(0 if backward else 1)]
		center = { left_of = left, right_of = right, middle_of = 0.5*(left+right) }.get(parts[0], center)
		break
	for i in range(bounds.size()):
		bounds[i] -= center
	return bounds

# Returns the indexes of the edges next to both curbs
static func roadway_range(lanes: Array) -> Vector2i:
	var first = 0
	var last = lanes.size()
	while first < last-1 and lanes[first].type == Lanes.SIDEWALK:
		first += 1
	while last-1 > first and lanes[last-1].type == Lanes.SIDEWALK:
		last -= 1
	return Vector2i(first, last)

static func _points(refs, nodes) -> PackedVector2Array:
	var points = PackedVector2Array()
	for ref in refs:
		points.append(nodes[ref])
	return points

# Driveways don't interrupt the streets they lead to
static func _splits(road, users) -> bool:
	var count = 0
	for user in users:
		if user.level >= road.level:
			count += 1
	return count > 1

static func _distances(points) -> PackedFloat32Array:
	var distances = PackedFloat32Array([ 0.0 ])
	for i in range(1, points.size()):
		distances.append(distances[-1]+points[i].distance_to(points[i-1]))
	return distances

# Marks where roads touch the ground, and leaves out the parts that pass above it
static func _add_outlines(outlines, road, points):
	var width = road.bounds[-1]-road.bounds[0]
	if road.elevation == null:
		outlines.append({ points = points, width = width })
		return
	var distances = _distances(points)
	var run = PackedVector2Array()
	var vertex = 0
	for i in range(road.elevation.distances.size()):
		var distance = min(road.elevation.distances[i], distances[-1])
		while vertex < points.size()-2 and distance > distances[vertex+1]:
			vertex += 1
		if road.elevation.heights[i] < 0.6:
			run.append(points[vertex].lerp(points[vertex+1], clamp(inverse_lerp(distances[vertex], distances[vertex+1], distance), 0.0, 1.0)))
		elif !run.is_empty():
			outlines.append({ points = run, width = width })
			run = PackedVector2Array()
	if !run.is_empty():
		outlines.append({ points = run, width = width })

# The offset is how far along the road the piece starts
static func _make_piece(road, refs, nodes, offset) -> Dictionary:
	var points = _points(refs, nodes)
	var distances = _distances(points)
	var piece = road.duplicate()
	piece.erase("bounds")
	piece.merge({
		refs = refs, points = points, distances = distances, length = distances[-1], elevation_offset = offset, base_bounds = road.bounds,
		roadway = roadway_range(road.lanes), start_bounds = null, end_bounds = null, shifts = [ ], curves = [ ], serial = 0, start_tangent = null, end_tangent = null,
		start_cut = 0.0, end_cut = 0.0, mark_start = 0.0, mark_end = distances[-1], gaps = [ ], crossings = [ ], stops = [ ], halts = [ ], nodes = [ ], curb_gaps = [ [ ], [ ] ], covered_curbs = [ [ ], [ ] ], covered_lines = [ [ ], [ ] ], signs = [ ], is_junction = [ false, false ], is_merge = [ false, false ], is_split = [ false, false ], is_side = false, is_inner = false,
	}, true)
	return piece

# Returns the direction that leads away from the end of a piece
static func _outward(end) -> Vector2:
	var points = end.piece.points
	return (points[1]-points[0]).normalized() if end.at_start else (points[-2]-points[-1]).normalized()

static func _set_cut(end, cut):
	var key = "start_cut" if end.at_start else "end_cut"
	end.piece[key] = max(end.piece[key], cut)

static func _connect(ref, node_ends, users, junctions, joins, splits):
	var top = 0
	var half_width = 0.0
	for user in users:
		top = max(top, user.level)
	for user in users:
		if user.level == top:
			var roadway = roadway_range(user.lanes)
			half_width = max(half_width, -user.bounds[roadway.x], user.bounds[roadway.y])
	var top_ends = [ ]
	for end in node_ends:
		if end.piece.level == top:
			top_ends.append(end)
		else:
			_set_cut(end, half_width)
			end.piece.is_junction[0 if end.at_start else 1] = true
	if top_ends.size() == 2:
		_join(joins, top_ends[0], top_ends[1], [ ])
	elif top_ends.size() > 2:
		var split = _find_split(top_ends)
		if split != null:
			splits.append(split)
			var along = [ split.road ]+split.halves+split.between
			if top_ends.size() == along.size():
				_share_tangent(split)
				for end in along:
					end.piece.is_merge[0 if end.at_start else 1] = true
				for end in split.between:
					end.piece.is_side = true
				return
		var through = _through_ends(top_ends) if split == null else [ ]
		if through.is_empty():
			junctions[ref] = top_ends
			return
		# Ramps end below the road that goes on, and it keeps its shape
		_join(joins, through[0], through[1], top_ends.filter(func(end): return !through.any(func(other): return is_same(end, other))))
		for end in top_ends:
			end.piece.is_merge[0 if end.at_start else 1] = true
			end.piece.is_side = end.piece.is_side or !through.has(end)

# Returns the end of a road for both directions, the ends of the two one-way halves that it splits into and those of turn lanes between them, or null
static func _find_split(ends):
	for road in ends:
		if road.piece.oneway or !_has_lane(road.piece, true) or !_has_lane(road.piece, false):
			continue
		var onward = ends.filter(func(end): return end.piece.oneway and _outward(end).dot(_outward(road)) < -cos(MAX_THROUGH_BEND))
		var halves = [ ]
		for is_leaving in [ true, false ]:
			var same = onward.filter(func(end): return _has_lane(end.piece, end.at_start) == is_leaving)
			if !same.is_empty():
				halves.append(same.reduce(func(best, end): return end if _half_score(end) > _half_score(best) else best))
		if halves.size() == 2:
			return { road = road, halves = halves, between = onward.filter(func(end): return !halves.any(func(half): return is_same(half, end))) }
	return null

# Halves keep the name of the road, and have more lanes than the turn lanes beside them
static func _half_score(end) -> int:
	return end.piece.lanes.size()+(20 if end.piece.name != "" else 0)-(40 if end.piece.is_link else 0)

# The road and both halves meet along one straight line
static func _share_tangent(split):
	var along = _outward(split.road)
	for end in [ split.road ]+split.halves:
		var out = along if is_same(end, split.road) else -along
		end.piece.is_split[0 if end.at_start else 1] = true
		if end.at_start:
			end.piece.start_tangent = out
		else:
			end.piece.end_tangent = -out

# Returns the two ends of a road that goes on straight while all others only join or leave it at a small angle, or an empty list for real junctions
static func _through_ends(ends) -> Array:
	var best = [ ]
	var best_score = -INF
	for i in range(ends.size()):
		for j in range(i):
			var bend = _outward(ends[i]).dot(_outward(ends[j]))
			var score = -bend
			for end in [ ends[i], ends[j] ]:
				score += end.piece.lanes.size()-(20 if end.piece.is_link else 0)
			if bend < -cos(MAX_THROUGH_BEND) and score > best_score:
				best = [ ends[i], ends[j] ]
				best_score = score
	for end in ends:
		if !best.is_empty() and !best.has(end) and (!end.piece.oneway or best.all(func(other): return _outward(end).dot(_outward(other)) < cos(MAX_LINK_ANGLE if end.piece.is_link and !other.piece.is_link else MAX_RAMP_ANGLE))):
			return [ ]
	return best

# Lines up two pieces where only the tags of the road change
static func _join(joins, a, b, branches):
	var tangent = (_outward(b)-_outward(a)).normalized()
	if tangent == Vector2.ZERO:
		return
	for end in [ a, b ]:
		var along = tangent if end == b else -tangent
		if end.at_start:
			end.piece.start_tangent = along
		else:
			end.piece.end_tangent = -along
	joins.append({ a = a, b = b, branches = branches })

static func _cut_junction(ends, scale):
	for end in ends:
		var piece = end.piece
		var shift = LaneAlignment.shift_at(piece, 0.0 if end.at_start else piece.length)
		var left = -piece.base_bounds[piece.roadway.x]-shift
		var right = piece.base_bounds[piece.roadway.y]+shift
		var outer_left = piece.base_bounds[piece.roadway.x]-piece.base_bounds[0]
		var outer_right = piece.base_bounds[-1]-piece.base_bounds[piece.roadway.y]
		var curbs = piece.curbs
		if !end.at_start:
			end.merge({ left = right, right = left, left_walk = outer_right, right_walk = outer_left, left_curb = curbs[1], right_curb = curbs[0] })
		else:
			end.merge({ left = left, right = right, left_walk = outer_left, right_walk = outer_right, left_curb = curbs[0], right_curb = curbs[1] })
		end.outward = _outward(end)
		end.cut = 1.0*scale
		piece.is_junction[0 if end.at_start else 1] = true
	ends.sort_custom(func(a, b): return a.outward.angle() < b.outward.angle())
	for i in range(ends.size()):
		var a = ends[i]
		var b = ends[(i+1)%ends.size()]
		var corner = _corner(a, b, a.right, b.left)
		if corner != null:
			a.cut = max(a.cut, min(corner.x+CORNER_RADIUS*scale, MAX_CUT*scale))
			b.cut = max(b.cut, min(corner.y+CORNER_RADIUS*scale, MAX_CUT*scale))
	for end in ends:
		_set_cut(end, end.cut)

# Returns how far along both roads their facing edges meet, or null when the roads continue each other
static func _corner(a, b, right, left):
	var angle = fposmod(b.outward.angle()-a.outward.angle(), TAU)
	if angle < 0.15 or angle > PI-0.3:
		return null
	return Vector2(max(0.0, (left+right*cos(angle))/sin(angle)), max(0.0, (right+left*cos(angle))/sin(angle)))

static func _fit_cuts(piece):
	var total = piece.start_cut+piece.end_cut
	if total > 0.9*piece.length:
		piece.start_cut *= 0.9*piece.length/total
		piece.end_cut *= 0.9*piece.length/total
	piece.mark_start = piece.start_cut
	piece.mark_end = piece.length-piece.end_cut

static func _crossing_style(tags) -> String:
	var markings = tags.get("crossing:markings", "")
	var crossing = tags.get("crossing", "")
	if markings == "no" or (markings == "" and !(crossing in [ "marked", "zebra", "uncontrolled", "traffic_signals" ])):
		return ""
	return "lines" if markings in LINE_CROSSINGS else "zebra"

static func _has_lane(piece, forward) -> bool:
	return piece.lanes.any(func(lane): return lane.type in [ Lanes.DRIVING, Lanes.BUS ] and lane.forward == forward)

# Tells whether the cars at a crossing already have the lights of an intersection or another signal, and its own lights are only for people on foot
static func _has_signals_nearby(piece, s: float, node_tags, ends, scale) -> bool:
	var reach = INTERSECTION_SIZE*scale
	for i in range(piece.refs.size()):
		if abs(piece.distances[i]-s) < reach and node_tags.get(piece.refs[i], { }).get("highway", "") == "traffic_signals":
			return true
	for at_start in [ true, false ]:
		if (s if at_start else piece.length-s) > reach:
			continue
		# Some mappers put the signals on the roads that lead to the intersection
		for end in ends.get(piece.refs[0 if at_start else -1], [ ]):
			for i in range(end.piece.refs.size()):
				if (end.piece.distances[i] if end.at_start else end.piece.length-end.piece.distances[i]) < reach and node_tags.get(end.piece.refs[i], { }).get("highway", "") == "traffic_signals":
					return true
	return false

# Places crossings, stop lines and signs, and keeps lane markings away from them
static func _add_controls(piece, node_tags, crossing_ways, junctions, ends, claimed, scale):
	var controls = [ "", "" ]
	var half = 0.5*CROSSING_WIDTH*scale
	var near = 10.0*scale
	for i in range(piece.refs.size()):
		var ref = piece.refs[i]
		var tags = node_tags.get(ref, { })
		var s = piece.distances[i]
		var highway = tags.get("highway", "")
		# Curbs drop where driveways join and where people cross
		for end in ends.get(ref, [ ]):
			if end.piece.level < piece.level and end.piece != piece:
				var along = (piece.points[min(i+1, piece.points.size()-1)]-piece.points[max(i-1, 0)]).normalized()
				var bounds = end.piece.base_bounds
				var width = (0.5*(bounds[-1]-bounds[0])+0.6*scale)/clamp(abs(_outward(end).cross(along)), 0.3, 1.0)
				piece.curb_gaps[1 if _outward(end).dot(_normal(along)) > 0 else 0].append(Vector2(s-width, s+width))
		if crossing_ways.has(ref) or tags.has("crossing"):
			for gaps in piece.curb_gaps:
				gaps.append(Vector2(s-half, s+half))
		if junctions.has(ref):
			if highway in [ "traffic_signals", "stop" ]:
				controls[0 if i == 0 else 1] = highway
			continue
		var signals = highway == "traffic_signals"
		if crossing_ways.has(ref) or tags.has("crossing"):
			var crossing_tags = crossing_ways.get(ref, { }).merged(tags, true)
			var style = _crossing_style(crossing_tags)
			if (crossing_tags.get("crossing", "") == "traffic_signals" or crossing_tags.get("crossing:signals", "") == "yes") and !claimed.has([ ref, "walkers" ]):
				claimed[[ ref, "walkers" ]] = true
				# Poles stand beside the crossing, and leave the corner of the intersection to other signs
				var shift = (half+0.4*scale)*(1 if s < 0.5*piece.length else -1)
				for side in [ -1, 1 ]:
					piece.signs.append({ kind = "walk_signal", position = s, forward = true, side = side, shift = shift })
			if style != "":
				if !claimed.has(ref):
					claimed[ref] = true
					piece.crossings.append({ position = s, style = style })
				var from_start = s-piece.start_cut
				var from_end = piece.length-piece.end_cut-s
				if piece.is_junction[0] and from_start < near and from_start <= from_end:
					piece.mark_start = max(piece.mark_start, s+half+1.0*scale)
				elif piece.is_junction[1] and from_end < near:
					piece.mark_end = min(piece.mark_end, s-half-1.0*scale)
				else:
					piece.gaps.append(Vector2(s-half-1.0*scale, s+half+1.0*scale))
					if signals or crossing_tags.get("crossing", "") == "traffic_signals" and !_has_signals_nearby(piece, s, node_tags, ends, scale):
						for forward in [ true, false ]:
							if !_has_lane(piece, forward):
								continue
							var position = s-(half+1.3*scale)*(1 if forward else -1)
							piece.stops.append({ position = position, forward = forward, dashed = false })
							piece.halts.append({ position = position, forward = forward, kind = "traffic_signals" })
							piece.signs.append({ kind = "traffic_signals", position = s+(half+1.3*scale)*(1 if forward else -1), forward = forward })
						signals = false
						highway = ""
		if signals or highway in [ "stop", "give_way" ]:
			var direction = tags.get("traffic_signals:direction", tags.get("direction", ""))
			for forward in [ true, false ]:
				if direction == ("backward" if forward else "forward") or !_has_lane(piece, forward):
					continue
				var to_end = piece.length-s if forward else s
				if direction == "" and !piece.oneway and to_end > piece.length-to_end:
					continue
				if piece.is_junction[1 if forward else 0] and to_end < 40.0*scale:
					controls[1 if forward else 0] = highway
				else:
					var position = s
					if ends.has(ref) and ends[ref].size() > 2:
						# Keeps clear of the driveway that joins here
						position = clamp(s-DRIVEWAY_SIZE*scale*(1 if forward else -1), 0.0, piece.length)
					piece.stops.append({ position = position, forward = forward, dashed = highway == "give_way" })
					piece.halts.append({ position = position, forward = forward, kind = "traffic_signals" if signals else highway })
					if highway != "give_way":
						if signals:
							position += LIGHT_DISTANCE*scale*(1 if forward else -1)
						piece.signs.append({ kind = highway, position = position, forward = forward })
	var is_short = piece.mark_end-piece.mark_start < 8.0*scale
	if is_short:
		piece.marked = false
		piece.painted = false
		piece.stops = [ ]
	piece.is_inner = controls[0] == "traffic_signals" and controls[1] == "traffic_signals" and piece.length < INTERSECTION_SIZE*scale
	for forward in [ true, false ]:
		var control = controls[1 if forward else 0]
		if control == "" or !_has_lane(piece, forward):
			continue
		var position = piece.mark_end-0.3*scale if forward else piece.mark_start+0.3*scale
		if !is_short:
			piece.stops.append({ position = position, forward = forward, dashed = control == "give_way" })
		if !piece.is_inner:
			piece.halts.append({ position = position, forward = forward, kind = control })
		if control == "traffic_signals" and !piece.is_inner:
			piece.signs.append({ kind = control, position = position, forward = forward, junction = piece.refs[-1 if forward else 0] })
		elif control == "stop" and !piece.is_inner:
			piece.signs.append({ kind = control, position = position, forward = forward })

# Lists the tiles that know a way. Some sources only send ways with a node inside of a tile, and others send all that cross it, which shows in the neighbors
static func tiles_of(way: Dictionary, refs: Array, nodes: Dictionary, tile_size: float) -> Dictionary:
	var result = { }
	for ref in refs:
		result[_tile_of(nodes[ref], tile_size)] = true
	var cells = way.get("cells", 0)
	for i in range(Elevation.CELLS.size()):
		if cells & (1 << i) != 0 and !result.has(Elevation.CELLS[i]):
			result[Elevation.CELLS[i]] = true
			result[EVERYWHERE] = true
	return result

static func is_known_in(tiles: Dictionary, tile: Vector2i) -> bool:
	return tiles.has(tile) or tiles.has(EVERYWHERE)

static func _tile_of(point: Vector2, tile_size: float) -> Vector2i:
	return Vector2i((point/tile_size).floor())

static func _normal(direction: Vector2) -> Vector2:
	return Vector2(-direction.y, direction.x)

# Samples the piece at its corners, tapers, cuts and tile borders
static func _add_stations(piece, rect, scale):
	var points = piece.points
	var count = points.size()
	var offsets = PackedVector2Array()
	for i in range(count):
		var before = (points[i]-points[i-1]).normalized() if i > 0 else Vector2.ZERO
		var after = (points[i+1]-points[i]).normalized() if i < count-1 else Vector2.ZERO
		var tangent = (before+after).normalized()
		if i == 0 and piece.start_tangent != null:
			tangent = piece.start_tangent
		if i == count-1 and piece.end_tangent != null:
			tangent = piece.end_tangent
		if tangent == Vector2.ZERO:
			tangent = before
		var side = before if i > 0 else after
		# The road and its halves need the same width where they meet
		var is_split = piece.is_split[0 if i == 0 else 1] and (i == 0 or i == count-1)
		offsets.append(_normal(tangent)/(1.0 if is_split else clamp(tangent.dot(side), 0.5, 1.0)))
	piece.vertex_offsets = offsets
	var stations = Array(piece.distances)
	stations.append(piece.start_cut)
	stations.append(piece.length-piece.end_cut)
	for i in range(count-1):
		for axis in [ 0, 1 ]:
			var low = min(points[i][axis], points[i+1][axis])/rect.size.x
			var high = max(points[i][axis], points[i+1][axis])/rect.size.x
			for border in range(ceili(low), floori(high)+1):
				stations.append(lerp(piece.distances[i], piece.distances[i+1], clamp(inverse_lerp(points[i][axis], points[i+1][axis], border*rect.size.x), 0.0, 1.0)))
	var taper = LaneAlignment.taper_length(piece, scale)
	stations.append_array(LaneAlignment.stations(piece, scale))
	if piece.is_raised:
		for distance in piece.elevation.distances:
			if distance > piece.elevation_offset and distance < piece.elevation_offset+piece.length:
				stations.append(distance-piece.elevation_offset)
	stations.append_array(piece.get("extra_stations", [ ]))
	stations.sort()
	piece.s = PackedFloat32Array()
	piece.positions = PackedVector2Array()
	piece.offsets = PackedVector2Array()
	piece.bounds = [ ]
	piece.visible = PackedByteArray()
	piece.heights = PackedFloat32Array()
	piece.tilts = PackedFloat32Array()
	# Heights of the ground below the middle, and raised pieces count from there
	piece.grounds = PackedFloat32Array()
	# Tells from 0 to 1 where a road stands on walls because a lower one beside it needs the ground
	piece.supports = PackedFloat32Array()
	var has_supports = piece.is_raised and piece.elevation.has("supports")
	var vertex = 0
	for s in stations:
		if !piece.s.is_empty() and s-piece.s[-1] < 0.01:
			continue
		while vertex < count-2 and s > piece.distances[vertex+1]:
			vertex += 1
		var t = clamp(inverse_lerp(piece.distances[vertex], piece.distances[vertex+1], s), 0.0, 1.0)
		var position = points[vertex].lerp(points[vertex+1], t)
		var curve = LaneAlignment.curve_at(piece, s)
		if curve != null:
			position = curve[0]
		if !piece.s.is_empty():
			# The tile where a segment starts also draws it across tiles that don't know the way
			var tile = _tile_of(0.5*(position+piece.positions[-1]), rect.size.x)
			var is_owner = !piece.is_foreign and (tile == Vector2i.ZERO or (!is_known_in(piece.tiles, tile) and _tile_of(points[vertex], rect.size.x) == Vector2i.ZERO))
			piece.visible.append(1 if is_owner else 0)
		piece.s.append(s)
		piece.positions.append(position)
		piece.tilts.append(0.0)
		if piece.get("terrain") != null:
			piece.grounds.append(scale*Elevation.height_at(piece.elevation, piece.elevation_offset+s, "grounds") if piece.is_raised else scale*Elevation.height_at(piece.profile, piece.elevation_offset+s) if piece.get("profile") != null else piece.terrain.smooth_at(position))
		piece.supports.append(Elevation.height_at(piece.elevation, piece.elevation_offset+s, "supports") if has_supports else 0.0)
		piece.heights.append(Elevation.height_at(piece.elevation, piece.elevation_offset+s)*scale if piece.is_raised else 0.0)
		piece.offsets.append(curve[1] if curve != null else _normal(points[vertex].direction_to(points[vertex+1])) if s > piece.distances[vertex]+0.01 and s < piece.distances[vertex+1]-0.01 and piece.level != PATH else offsets[vertex].lerp(offsets[vertex+1], t))
		var bounds = piece.base_bounds.duplicate()
		for at_start in [ true, false ]:
			var target = piece.start_bounds if at_start else piece.end_bounds
			var distance = s if at_start else piece.length-s
			if target != null and distance < taper:
				for i in range(bounds.size()):
					bounds[i] = lerp(target[i], bounds[i], smoothstep(0.0, taper, distance))
		var shift = LaneAlignment.shift_at(piece, s)
		for i in range(bounds.size()):
			bounds[i] += shift
		piece.bounds.append(bounds)

# Roads that run beside each other at different heights share the space between them. Shoulders give way first, and lanes only lose a little
static func _trim_sides(pieces, scale):
	var roads = pieces.filter(func(piece): return piece.level == ROAD and (piece.is_highway or piece.is_raised))
	var grid = _segment_grid(roads, 2.0*CELL*scale)
	var all_limits = [ ]
	for piece in roads:
		var limits = [ PackedFloat32Array(), PackedFloat32Array() ]
		for i in range(piece.positions.size()):
			var free = _free_sides(piece, i, grid, scale)
			limits[0].append(free.x)
			limits[1].append(free.y)
		all_limits.append(limits)
	for n in range(roads.size()):
		var piece = roads[n]
		var travel = _travel_range(piece)
		for side in range(2):
			var limits = all_limits[n][side]
			if Array(limits).min() == INF:
				continue
			for order in [ range(1, limits.size()), range(limits.size()-2, -1, -1) ]:
				for i in order:
					var before = i-1 if order[0] == 1 else i+1
					limits[i] = min(limits[i], limits[before]+SIDE_TAPER*abs(piece.s[i]-piece.s[before]))
			for i in range(limits.size()):
				var bounds = piece.bounds[i]
				var limit = max(limits[i], (bounds[travel.y] if side == 1 else -bounds[travel.x])-MAX_LANE_TRIM*scale)
				for j in range(bounds.size()):
					bounds[j] = min(bounds[j], limit) if side == 1 else max(bounds[j], -limit)
				piece.bounds[i] = bounds

# Returns how wide a road can be on its left and right, and INF without a road at another height beside it
static func _free_sides(piece, station: int, grid, scale) -> Vector2:
	var result = Vector2(INF, INF)
	var point = piece.positions[station]
	var direction = piece.offsets[station].normalized()
	var height = _surface_height(piece, station, station, 0.0)
	var cell = Vector2i((point/(2.0*CELL*scale)).floor())
	for x in range(cell.x-1, cell.x+2):
		for y in range(cell.y-1, cell.y+2):
			for entry in grid.get(Vector2i(x, y), [ ]):
				var other = entry[0]
				var i = entry[1]
				if is_same(other, piece):
					continue
				var along = other.positions[i+1]-other.positions[i]
				var t = (point-other.positions[i]).dot(along)/along.length_squared()
				if t < 0 or t > 1 or abs(_normal(along.normalized()).dot(direction)) < 0.85:
					continue
				var step = abs(_surface_height(other, i, i+1, t)-height)
				if step < MIN_SIDE_STEP*scale or step > MAX_SIDE_STEP*scale:
					continue
				var across = (other.positions[i]+t*along-point).dot(direction)
				var side = 1 if across > 0 else 0
				var own = piece.bounds[station][-1] if side == 1 else -piece.bounds[station][0]
				# The other road may run the other way
				var is_right = (other.offsets[i].dot(direction) > 0) != (side == 1)
				var beside = lerp(other.bounds[i][-1], other.bounds[i+1][-1], t) if is_right else -lerp(other.bounds[i][0], other.bounds[i+1][0], t)
				if own > 0 and beside > 0 and own+beside > abs(across)-SIDE_GAP*scale:
					result[side] = min(result[side], max(0.0, abs(across)-SIDE_GAP*scale)*own/(own+beside))
	return result

static func _surface_height(piece, i: int, j: int, t: float) -> float:
	var ground = lerp(piece.grounds[i], piece.grounds[j], t) if !piece.grounds.is_empty() else 0.0
	return ground+lerp(piece.heights[i], piece.heights[j], t)

# Roads get typical widths, and paths that are mapped beside a bridge have to make room for them
static func _move_paths_aside(pieces, raised, road_uses, scale):
	var grid = _segment_grid(raised.filter(func(piece): return piece.level != PATH), CELL*scale)
	if grid.is_empty():
		return
	var paths = pieces.filter(func(piece): return piece.level == PATH)
	# Paths share their shift where they meet, and stay in place where they meet a road
	var shared = { }
	var is_moving = false
	for path in paths:
		path.shifts = PackedVector2Array()
		for i in range(path.positions.size()):
			path.shifts.append(_shift_from_roads(path, i, grid, scale) if path.is_raised else Vector2.ZERO)
			is_moving = is_moving or path.shifts[i] != Vector2.ZERO
	# Every round passes the shifts on to the next paths
	for round in range(3 if is_moving else 0):
		for path in paths:
			for i in range(path.refs.size()):
				var station = _station_at(path, path.distances[i])
				if road_uses.has(path.refs[i]):
					shared[path.refs[i]] = Vector2.ZERO
				elif path.shifts[station].length_squared() > shared.get(path.refs[i], Vector2.ZERO).length_squared():
					shared[path.refs[i]] = path.shifts[station]
		for path in paths:
			for i in range(path.refs.size()):
				if shared.has(path.refs[i]):
					path.shifts[_station_at(path, path.distances[i])] = shared[path.refs[i]]
			_ease_shifts(path)
			for i in range(path.refs.size()):
				if road_uses.has(path.refs[i]):
					for j in range(path.shifts.size()):
						path.shifts[j] = path.shifts[j].limit_length(2.0*PATH_SHIFT*abs(path.s[j]-path.distances[i]))
	for path in paths:
		for i in range(path.positions.size()):
			path.positions[i] += path.shifts[i]
		path.erase("shifts")

static func _station_at(piece, distance: float) -> int:
	var i = clampi(piece.s.bsearch(distance), 0, piece.s.size()-1)
	return i-1 if i > 0 and distance-piece.s[i-1] < piece.s[i]-distance else i

# Shifts fade out along the path in both directions
static func _ease_shifts(path):
	var count = path.shifts.size()
	for order in [ range(1, count), range(count-2, -1, -1) ]:
		for i in order:
			var before = i-1 if order[0] == 1 else i+1
			var length = path.shifts[before].length()-PATH_SHIFT*abs(path.s[i]-path.s[before])
			if length > path.shifts[i].length():
				path.shifts[i] = path.shifts[before].normalized()*length

# Returns how far a point of a path has to move until its deck fits beside the roads that run along it
static func _shift_from_roads(path, station: int, grid, scale) -> Vector2:
	var point = path.positions[station]
	var direction = path.offsets[station].normalized()
	var half_width = 0.5*(path.base_bounds[-1]-path.base_bounds[0])
	var result = Vector2.ZERO
	var cell = Vector2i((point/(CELL*scale)).floor())
	for x in range(cell.x-1, cell.x+2):
		for y in range(cell.y-1, cell.y+2):
			for entry in grid.get(Vector2i(x, y), [ ]):
				var road = entry[0]
				var i = entry[1]
				var along = road.positions[i+1]-road.positions[i]
				var t = (point-road.positions[i]).dot(along)/along.length_squared()
				var normal = _normal(along.normalized())
				if t < 0 or t > 1 or abs(normal.dot(direction)) < 0.85 or abs(lerp(road.heights[i], road.heights[i+1], t)-path.heights[station]) > PATH_CLEARANCE*scale:
					continue
				var across = (point-road.positions[i]).dot(normal)
				var side = 1.0 if across > lerp(road.bounds[i][0]+road.bounds[i][-1], road.bounds[i+1][0]+road.bounds[i+1][-1], t)*0.5 else -1.0
				var edge = lerp(road.bounds[i][-1], road.bounds[i+1][-1], t) if side > 0 else -lerp(road.bounds[i][0], road.bounds[i+1][0], t)
				var missing = edge+half_width+(2.0*DECK_EDGE+PATH_GAP)*scale-side*across
				if missing > 0 and missing > result.dot(side*normal):
					result += side*normal*(missing-result.dot(side*normal))
	return result

# Returns the point of a piece at a distance along it and an offset to its right
static func point_at(piece: Dictionary, s: float, offset: float) -> Vector2:
	var i = clampi(piece.s.bsearch(s)-1, 0, piece.s.size()-2)
	var t = (s-piece.s[i])/(piece.s[i+1]-piece.s[i])
	return piece.positions[i].lerp(piece.positions[i+1], t)+offset*piece.offsets[i].lerp(piece.offsets[i+1], t)

# Returns how far above the ground a piece runs at an offset to its right, in tile units
static func height_at(piece: Dictionary, s: float, offset: float = 0.0) -> float:
	var i = clampi(piece.s.bsearch(s)-1, 0, piece.s.size()-2)
	var t = clamp((s-piece.s[i])/(piece.s[i+1]-piece.s[i]), 0.0, 1.0)
	return lerp(piece.heights[i]+offset*piece.tilts[i], piece.heights[i+1]+offset*piece.tilts[i+1], t)+slant_at(piece, i, t, point_at(piece, s, offset))

# Raised pieces stay flat across a slope, and this tells how much higher the ground is below their middle than below another point
static func slant_at(piece: Dictionary, i: int, t: float, point: Vector2) -> float:
	if !piece.is_raised or piece.get("terrain") == null:
		return 0.0
	return _slant(piece, i, t, point, piece.terrain)

# Returns the height of a corner of a piece above the sea. Never add the ground to heights without this, because raised pieces ignore its bumps
static func height_above_sea(piece: Dictionary, i: int, terrain) -> float:
	if terrain == null:
		return piece.heights[i]
	var segment = mini(i, piece.heights.size()-2)
	return piece.heights[i]+terrain.ground_at(piece.positions[i])+(_slant(piece, segment, i-segment, piece.positions[i], terrain) if piece.is_raised else 0.0)

static func _slant(piece: Dictionary, i: int, t: float, point: Vector2, terrain) -> float:
	var share = 1.0 if piece.is_bridge else max(smoothstep(0.0, LOW, abs(lerp(piece.heights[i], piece.heights[i+1], t))), lerp(piece.supports[i], piece.supports[i+1], t))
	return share*(lerp(piece.grounds[i], piece.grounds[i+1], t)-terrain.ground_at(point)) if share > 0 else 0.0

# Ramps and the ends of walls bend with the ground until they reach this height in units, and become as straight as a bridge on the way
const LOW = 1.5

static func is_low(piece: Dictionary, i: int) -> bool:
	return !piece.is_bridge and min(piece.supports[i], piece.supports[i+1]) < 1 and max(abs(piece.heights[i]), abs(piece.heights[i+1])) < LOW

static func is_visible_at(piece: Dictionary, s: float) -> bool:
	return piece.visible[clampi(piece.s.bsearch(s)-1, 0, piece.visible.size()-1)] == 1

# Signs stand beside the road on the side that traffic drives on
static func _place_sign(piece, control, scale, drive_on_left) -> Dictionary:
	var bounds = piece.base_bounds
	var offset = bounds[piece.roadway.x]-SIGN_DISTANCE*scale if control.forward == drive_on_left else bounds[piece.roadway.y]+SIGN_DISTANCE*scale
	var s = clamp(control.position, 0.1, piece.length-0.1)
	var direction = _direction_at(piece, s, control.forward)
	var position = point_at(piece, s, offset)
	var result = _sign(control.kind, position, direction, _reaches(piece, control, position, direction, scale) if control.kind == "traffic_signals" else [ ])
	result.height = height_at(piece, s, offset)
	return result

# People on the other side of the road look at it, and it stands behind the curb
static func _place_walk_signal(piece, control, scale) -> Dictionary:
	var s = clamp(control.position+control.shift, 0.1, piece.length-0.1)
	var offset = piece.base_bounds[piece.roadway.y if control.side > 0 else piece.roadway.x]+control.side*WALK_SIGNAL_DISTANCE*scale
	var result = _sign("walk_signal", point_at(piece, s, offset), control.side*_normal(_direction_at(piece, s, true)), [ ])
	result.height = height_at(piece, s, offset)
	return result

static func _direction_at(piece, s, forward) -> Vector2:
	var direction = (point_at(piece, s+0.1, 0.0)-point_at(piece, s-0.1, 0.0)).normalized()
	return direction if forward else -direction

# Returns how far to the right of a pole each lane goes by, when seen by its drivers
static func _reaches(piece, control, pole, direction, scale) -> Array:
	var reaches = [ ]
	var s = clamp(control.position, 0.1, piece.length-0.1)
	for i in range(piece.lanes.size()):
		if piece.lanes[i].type in [ Lanes.DRIVING, Lanes.BUS ] and piece.lanes[i].forward == control.forward:
			var reach = (point_at(piece, s, 0.5*(piece.base_bounds[i]+piece.base_bounds[i+1]))-pole).dot(_normal(direction))
			if abs(reach) < MAX_ARM*scale:
				reaches.append(reach)
	return reaches

# OSM only tells where cars stop, and drivers there look for the light on the far side of the intersection
static func _place_far_light(piece, control, ends, uses, junctions, nodes, pieces, scale, drive_on_left) -> Dictionary:
	var s = clamp(control.position, 0.1, piece.length-0.1)
	var direction = _direction_at(piece, s, control.forward)
	var ref = control.junction
	var previous = piece
	var exit = null
	for hop in range(3):
		var straightest = 0.7
		exit = null
		for end in ends.get(ref, [ ]):
			if end.piece != previous and _outward(end).dot(direction) > straightest:
				straightest = _outward(end).dot(direction)
				exit = end
		if exit == null:
			break
		# Short roads between two junctions lead through the middle of a larger intersection
		var next = exit.piece.refs[-1 if exit.at_start else 0]
		if !junctions.has(next) or !(exit.piece.is_inner or exit.piece.length < 0.6*INTERSECTION_SIZE*scale):
			break
		ref = next
		previous = exit.piece
	var side = -1.0 if drive_on_left else 1.0
	var pole
	if exit != null:
		var roadway = exit.piece.roadway
		var edge = exit.piece.base_bounds[roadway.x if exit.at_start == drive_on_left else roadway.y]
		pole = _end_point(exit, (edge if exit.at_start else -edge)+side*SIGN_DISTANCE*scale)
	else:
		var half_width = 0.0
		for road in uses[ref]:
			var roadway = roadway_range(road.lanes)
			half_width = max(half_width, -road.bounds[roadway.x], road.bounds[roadway.y])
		var edge = piece.base_bounds[piece.roadway.y if control.forward != drive_on_left else piece.roadway.x]
		pole = nodes[ref]+direction*(half_width+SIGN_DISTANCE*scale)+side*_normal(direction)*(abs(edge)+SIGN_DISTANCE*scale)
	var steps = 0
	while steps < 8 and _is_on_road(pole, pieces, [ ]):
		pole += side*_normal(direction)*scale
		steps += 1
	var light = _sign("traffic_signals", pole, direction, _reaches(piece, control, pole, direction, scale))
	if steps == 8 or light.reaches.is_empty():
		# There is no room beside the road, and the light hangs over the middle
		light = _sign("traffic_signals", nodes[ref], direction, _reaches(piece, control, nodes[ref], direction, scale))
		light.has_pole = false
	var end = exit if exit != null else { piece = piece, at_start = !control.forward }
	light.height = height_at(end.piece, 0.0 if end.at_start else end.piece.length)
	return light

# Lights of streets that cross each other belong to different phases
static func _sign(kind, position, direction, reaches) -> Dictionary:
	return { kind = kind, position = position, direction = direction, reaches = reaches, has_pole = true, height = 0.0, phase = 0 if abs(direction.x) > abs(direction.y) else 1 }

# Finds where the curbs and edge lines of roads that split or merge would run across the lanes of the other road
static func _open_edges(pieces, scale):
	var roads = pieces.filter(func(piece): return piece.level != PATH)
	var grid = _segment_grid(roads.filter(func(piece): return (piece.is_junction+piece.is_merge).has(true)), CELL*scale)
	var step = 1.5*scale
	for piece in roads:
		if !piece.visible.has(1):
			continue
		# How far the lines of a ramp lie on the other road, at its start and end
		var hidden = [ [ ], [ ] ]
		for side in range(2):
			var outer = piece.roadway.y if side == 1 else piece.roadway.x
			for is_line in [ false, true ]:
				var edge = _travel_range(piece)[side] if is_line else outer
				var ranges = piece["covered_lines" if is_line else "covered_curbs"][side]
				for at_start in [ true, false ]:
					var index = 0 if at_start else 1
					if !piece.is_junction[index] and !piece.is_merge[index]:
						continue
					# Follows the edge away from the junction until it's clear of the other road
					var from = piece.start_cut if at_start else piece.end_cut
					var distance = from
					var last = -1.0
					while distance < piece.length and distance-max(last, from) < 5.0*scale:
						var s = distance if at_start else piece.length-distance
						if _is_on_lane(point_at(piece, s, edge_at(piece, s, edge)), height_at(piece, s), piece, grid, is_line, scale):
							last = distance
						distance += step
					if last >= 0:
						last += step
						ranges.append(Vector2(0.0, last) if at_start else Vector2(piece.length-last, piece.length))
					if is_line and piece.is_side and piece.is_merge[index]:
						hidden[index].append(max(last, 0.0))
		if !hidden[0].is_empty():
			piece.mark_start = max(piece.mark_start, min(hidden[0].min(), 0.9*piece.length))
		if !hidden[1].is_empty():
			piece.mark_end = max(min(piece.mark_end, piece.length-hidden[1].min()), piece.mark_start)

# Returns the outer edges of the lanes for traffic, without the shoulders
static func _travel_range(piece) -> Vector2i:
	var result = piece.roadway
	if piece.lanes[result.x].type == Lanes.SHOULDER and result.y > result.x+1:
		result.x += 1
	if piece.lanes[result.y-1].type == Lanes.SHOULDER and result.y > result.x+1:
		result.y -= 1
	return result

static func edge_at(piece, s: float, edge: int) -> float:
	var i = clampi(piece.s.bsearch(s)-1, 0, piece.s.size()-2)
	return lerp(piece.bounds[i][edge], piece.bounds[i+1][edge], clamp((s-piece.s[i])/(piece.s[i+1]-piece.s[i]), 0.0, 1.0))

static func _is_on_lane(point, height, own, grid, is_line, scale) -> bool:
	for entry in grid.get(Vector2i((point/(CELL*scale)).floor()), [ ]):
		var piece = entry[0]
		var i = entry[1]
		if is_same(piece, own) or piece.level < own.level:
			continue
		var along = piece.positions[i+1]-piece.positions[i]
		var t = (point-piece.positions[i]).dot(along)/along.length_squared()
		if t < 0 or t > 1 or abs(lerp(piece.heights[i], piece.heights[i+1], t)-height) > 1.5*scale:
			continue
		var edges = _travel_range(piece) if is_line else piece.roadway
		var across = (point-piece.positions[i]).dot(_normal(along.normalized()))
		if across > lerp(piece.bounds[i][edges.x], piece.bounds[i+1][edges.x], t)+0.15*scale and across < lerp(piece.bounds[i][edges.y], piece.bounds[i+1][edges.y], t)-0.15*scale:
			return true
	return false

# Puts street names on the outer corners of an intersection, even when it consists of several junctions
static func _add_name_signs(network, junctions, pieces, nodes, rect, scale):
	var groups = [ ]
	for ref in junctions:
		var ends = junctions[ref]
		var names = { }
		var corners = [ ]
		for i in range(ends.size()):
			var a = ends[i]
			var b = ends[(i+1)%ends.size()]
			names[a.piece.name] = true
			var angle = fposmod(b.outward.angle()-a.outward.angle(), TAU)
			if a.piece.name == "" or b.piece.name == "" or a.piece.name == b.piece.name or angle < 0.6 or angle > PI-0.6:
				continue
			var corner = _corner(a, b, a.right, b.left)
			if corner.x < MAX_CUT*scale and corner.y < MAX_CUT*scale:
				var position = nodes[ref]+a.outward*corner.x+_normal(a.outward)*a.right+NAME_SIGN_DISTANCE*scale*(a.outward+b.outward).normalized()
				corners.append({ kind = "street_name", position = position, height = height_at(a.piece, 0.0 if a.at_start else a.piece.length), names = [ a.piece.name, b.piece.name ], directions = [ a.outward, b.outward ] })
		if corners.is_empty():
			continue
		var key = names.keys()
		key.sort()
		var group = null
		for candidate in groups:
			if candidate.key == key and candidate.centers[0].distance_to(nodes[ref]) < INTERSECTION_SIZE*scale:
				group = candidate
				break
		if group == null:
			group = { key = key, centers = [ ], corners = [ ] }
			groups.append(group)
		group.centers.append(nodes[ref])
		group.corners.append_array(corners)
	for group in groups:
		var middle = Vector2.ZERO
		for center in group.centers:
			middle += center/group.centers.size()
		if !rect.has_point(middle):
			continue
		var sign_count = 2 if group.corners.size() > 3 else 1
		var from = middle
		while sign_count > 0 and !group.corners.is_empty():
			var corner = _farthest_corner(group.corners, from)
			group.corners.erase(corner)
			if !_is_on_road(corner.position, pieces, network.junctions):
				network.signs.append(corner)
				from = corner.position
				sign_count -= 1

# Tells drivers at every arm of a junction which way one-way roads run, and where they must not enter
static func _add_one_way_signs(network, ends, center, pieces, scale, drive_on_left):
	var side = -1.0 if drive_on_left else 1.0
	for road in ends:
		var is_wide = road.piece.lanes.filter(func(lane): return lane.type in [ Lanes.DRIVING, Lanes.BUS ]).size() > 1
		if !road.at_start and !road.piece.is_roundabout and _is_one_way(road.piece) and _arrivals(ends, road).any(func(end): return road.outward.dot(-end.outward) > -0.6):
			for sides in [ [ side ], [ -side ] ] if is_wide else [ [ side, -side ] ]:
				_add_free_sign(network, "no_entry", sides.map(func(at): return _beside_end(road, at, 2.5, scale)), road.outward, road, pieces, scale)
	for road in ends:
		var travel = road.outward if road.at_start else -road.outward
		# One sign is enough for a road that goes on behind the junction
		if !_is_one_way(road.piece) or (!road.at_start and ends.any(func(other): return other.at_start and _is_one_way(other.piece) and other.outward.dot(travel) > 0.7)):
			continue
		for end in _arrivals(ends, road):
			var heading = -end.outward
			# Roads that merge or run on don't need a sign
			if abs(heading.dot(travel)) > 0.7:
				continue
			var right = _normal(heading)
			var turn = 1.0 if right.dot(travel) > 0 else -1.0
			var ahead = center+heading*(max(road.left, road.right)/max(abs(right.dot(travel)), 0.5)+SIGN_DISTANCE*scale)
			var places = [ ahead-turn*right*(end.right+SIGN_DISTANCE*scale), ahead+turn*right*(end.left+SIGN_DISTANCE*scale), _beside_end(end, -side, 0.5, scale) ]
			if !ends.any(func(other): return other.outward.dot(heading) > 0.7):
				places.push_front(ahead)
			_add_free_sign(network, "one_way", places, heading, road, pieces, scale, turn)

# Every tile adds the signs for the splits inside of it, even when they stand in a neighbor
static func _add_guide_signs(network, ends, node_tags, nodes, rect, pieces, raised, scale, highways):
	var signs = [ ]
	var is_free = func(position, height): return !_is_on_road(position, pieces, network.junctions, height, 3.0*scale)
	var is_open = func(position, height, own):
		return !raised.any(func(piece):
			if is_same(piece, own) or !piece.area.has_point(position):
				return false
			var above = _height_near(piece, position)-height
			return above > 3.5*scale and above < Guides.CLEARANCE*scale and _distance_to(piece, position) < 0.5*(piece.base_bounds[-1]-piece.base_bounds[0])+6.0*scale)
	for ref in ends:
		if rect.has_point(nodes[ref]) and ends[ref].any(func(end): return end.piece.guide != null):
			signs.append_array(Guides.signs_at(ends[ref].filter(func(end): return end.piece.level == ROAD), node_tags.get(ref, { }), scale, is_free, is_open,
				func(heading): return AdvanceSigns.look_ahead(highways, ref, heading, scale) if !highways.is_empty() else [ ],
				func(heading, routes): return AdvanceSigns.find_names(highways, ref, heading, routes) if !highways.is_empty() else [ ]))
	signs = Guides.thin_out(signs, scale)
	if !highways.is_empty():
		for sign_ahead in AdvanceSigns.build(highways, pieces, rect, scale, is_free, is_open):
			if !signs.any(func(other): return other.direction.dot(sign_ahead.direction) > 0.7 and other.position.distance_to(sign_ahead.position) < Guides.MIN_SPACE*2.0*scale and abs(sign_ahead.direction.cross(other.position-sign_ahead.position)) < Guides.SAME_ROAD*scale and abs(other.height-sign_ahead.height) < 3.0*scale):
				signs.append(sign_ahead)
	network.signs.append_array(signs)
	for ref in ends:
		if node_tags.has(ref) and rect.has_point(nodes[ref]):
			var gore = Guides.gore_at(ends[ref].filter(func(end): return end.piece.level == ROAD), node_tags[ref], scale, is_free)
			if gore != null:
				network.signs.append(gore)

static func _distance_to(piece, point) -> float:
	var nearest = INF
	for i in range(piece.points.size()-1):
		nearest = min(nearest, point.distance_to(Geometry2D.get_closest_point_to_segment(point, piece.points[i], piece.points[i+1])))
	return nearest

# Lists the other arms that bring cars to a junction
static func _arrivals(ends, road) -> Array:
	return ends.filter(func(end): return !is_same(end, road) and _has_lane(end.piece, !end.at_start) and (end.piece.level == ROAD or road.piece.level == ROAD))

static func _is_one_way(piece) -> bool:
	return piece.level != PATH and _has_lane(piece, true) and !_has_lane(piece, false)

# Returns a place beside the road, where 1 is on the right when looking away from the junction
static func _beside_end(end, side, distance, scale) -> Vector2:
	var piece = end.piece
	var edge = end.right if side > 0 else end.left
	var s = min((piece.start_cut if end.at_start else piece.end_cut)+distance*scale, piece.length)
	var offset = side*(edge+SIGN_DISTANCE*scale)
	return point_at(piece, s, offset) if end.at_start else point_at(piece, piece.length-s, -offset)

# Uses the first place that's clear of roads, moves outward up to two steps to find it, and shares the post of a parallel sign
static func _add_free_sign(network, kind, places, direction, road, pieces, scale, turn = 0.0):
	if height_at(road.piece, 0.0 if road.at_start else road.piece.length) > 0.5*scale:
		return
	var result = _sign(kind, places[0], direction, [ ])
	result.turn = turn
	result.stack = 0
	for place in places:
		for step in range(3):
			var position = place+step*SIGN_SPACE*scale*direction
			var near = network.signs.filter(func(other): return other.position.distance_to(position) < POST_SPACE*scale)
			var parallel = near.filter(func(other): return other.has("stack") and abs(other.direction.dot(direction)) > 0.9)
			if !parallel.is_empty():
				# Two signs per side are all that a post can hold
				var below = network.signs.filter(func(other): return other.position == parallel[0].position and other.direction.dot(direction) > 0)
				if below.size() > 1 or below.any(func(other): return other.kind == kind):
					continue
				result.position = parallel[0].position
				result.stack = below.size()
			elif near.any(func(other): return other.position.distance_to(position) < SIGN_SPACE*scale) or _is_on_road(position, pieces, network.junctions):
				continue
			else:
				result.position = position
			network.signs.append(result)
			return

# Pass a height to leave out the roads that run far above or below it
static func _is_on_road(position, pieces, junctions, height = null, reach = 0.0) -> bool:
	if junctions.any(func(junction): return (height == null or abs(junction.get("center_height", 0.0)-height) < reach) and Geometry2D.is_point_in_polygon(position, junction.outline)):
		return true
	for piece in pieces:
		# Signs may stand on a sidewalk but not on a bike path
		if piece.level == PATH and !piece.lanes.any(func(lane): return lane.type == Lanes.BIKING):
			continue
		var left = piece.base_bounds[piece.roadway.x]
		var right = piece.base_bounds[piece.roadway.y]
		if !piece.has("box"):
			piece.box = Rect2(piece.points[0], Vector2.ZERO)
			for point in piece.points:
				piece.box = piece.box.expand(point)
			piece.box = piece.box.grow(max(abs(left), abs(right))+0.1)
		if !piece.box.has_point(position):
			continue
		for i in range(piece.points.size()-1):
			var along = piece.points[i+1]-piece.points[i]
			var offset = position-piece.points[i]
			var s = offset.dot(along)
			if s > 0 and s < along.length_squared():
				var across = offset.dot(_normal(along.normalized()))
				if across > left and across < right and (height == null or abs(_height_near(piece, position)-height) < reach):
					return true
	return false

static func _farthest_corner(corners, point) -> Dictionary:
	var farthest = corners[0]
	for corner in corners:
		if corner.position.distance_squared_to(point) > farthest.position.distance_squared_to(point):
			farthest = corner
	return farthest

# Some stop signs are mapped where they stand, and face the traffic of the nearest road unless they have a direction
static func _add_roadside_sign(signs, tags, position, pieces, scale, drive_on_left):
	if tags.get("highway", "") != "stop" and !Array(tags.get("traffic_sign", "").replace(";", ",").split(",")).any(func(code): return code.strip_edges() in STOP_SIGNS):
		return
	var facing = Roofs.parse_direction(tags.get("direction", ""), PackedVector2Array())
	if facing != Vector2.ZERO:
		signs.append(_sign("stop", position, -facing, [ ]))
		return
	var nearest = 20.0*scale
	var direction = Vector2.ZERO
	for piece in pieces:
		if piece.level == PATH:
			continue
		for i in range(piece.points.size()-1):
			var point = Geometry2D.get_closest_point_to_segment(position, piece.points[i], piece.points[i+1])
			if point.distance_to(position) < nearest:
				nearest = point.distance_to(position)
				var along = (piece.points[i+1]-piece.points[i]).normalized()
				var is_right = _normal(along).dot(position-point) > 0
				direction = along if is_right != drive_on_left else -along
	if direction != Vector2.ZERO:
		signs.append(_sign("stop", position, direction, [ ]))

static func _junction_shape(center, ends, raised, scale) -> Dictionary:
	var outline = PackedVector2Array()
	var corners = [ ]
	var is_raised = ends.any(func(end): return end.piece.is_raised)
	var end_pieces = ends.map(func(end): return end.piece)
	var sides = [ ]
	for i in range(ends.size()):
		var a = ends[i]
		var b = ends[(i+1)%ends.size()]
		outline.append(_end_point(a, -a.left))
		var curb = _corner_curve(center, a, b, 0.0, 0.0, scale)
		outline.append_array(curb)
		if is_raised:
			sides.append({ points = _corner_curve(center, a, b, a.right_walk+DECK_EDGE*scale, b.left_walk+DECK_EDGE*scale, scale) })
		if a.right_curb and b.left_curb:
			corners.append({ inner = curb, outer = _corner_curve(center, a, b, CURB_WIDTH*scale, CURB_WIDTH*scale, scale), curb = true })
		if a.right_walk > 0 and b.left_walk > 0:
			corners.append({ inner = curb, outer = _corner_curve(center, a, b, a.right_walk, b.left_walk, scale), curb = false, has_curb = a.right_curb and b.left_curb })
	var main = ends[0].piece
	for end in ends:
		if end.piece.lanes.size() > main.lanes.size():
			main = end.piece
	var result = { center = center, outline = outline, corners = corners, surface = main.surface, layer = main.layer, is_raised = is_raised, is_tunnel = end_pieces.all(func(piece): return piece.is_tunnel), is_covered = end_pieces.all(func(piece): return piece.is_sunken), sides = sides, is_bridge = main.is_bridge, pieces = end_pieces }
	if is_raised:
		var edges = ends.map(func(end): return [ _end_point(end, -end.left-end.left_walk-DECK_EDGE*scale), _end_point(end, end.right+end.right_walk+DECK_EDGE*scale) ])
		result.center_height = Surface.height_at(center, end_pieces, edges, raised, scale)
		result.heights = Surface.ring_heights(center, outline, Surface.ring_count(center, outline, scale), end_pieces, edges, raised, scale)
		for side in sides:
			side.heights = Surface.ring_heights(center, side.points, 1, end_pieces, edges, raised, scale)
		for corner in corners:
			for edge in [ "inner", "outer" ]:
				corner[edge+"_heights"] = Surface.ring_heights(center, corner[edge], 1, end_pieces, edges, raised, scale)[1]
	return result

static func _end_point(end, offset) -> Vector2:
	var piece = end.piece
	return point_at(piece, piece.start_cut, offset) if end.at_start else point_at(piece, piece.length-piece.end_cut, -offset)

# Follows the curb from the right side of one road to the left side of the next one
static func _corner_curve(center, a, b, right_extra, left_extra, scale) -> PackedVector2Array:
	var first = _end_point(a, a.right+right_extra)
	var last = _end_point(b, -b.left-left_extra)
	var curve = PackedVector2Array([ first ])
	var corner = _corner(a, b, a.right+right_extra, b.left+left_extra)
	var control = 0.5*(first+last)
	if corner != null and corner.x < MAX_CUT*scale and corner.y < MAX_CUT*scale:
		control = center+a.outward*corner.x+_normal(a.outward)*(a.right+right_extra)
	var radius = CORNER_RADIUS*scale
	var from = control+(first-control).limit_length(radius)
	var to = control+(last-control).limit_length(radius)
	for i in range(7):
		var t = i/6.0
		curve.append(from.lerp(control, t).lerp(control.lerp(to, t), t))
	curve.append(last)
	return curve

# Railings stand where the ground this far beside a road is lower by the second number, both in meters
const DROP_REACH = 3.0
const DROP = 0.9
# Roads up to this height above the ground stand on earth, in meters
const FLUSH_HEIGHT = 0.6
# Junctions that lie lower than this may open the ground, because the roads around them still move a little afterwards
const NEAR_GROUND = 0.1

# Adds the structure that carries raised roads as quads with a wall flag for both sides, and the piers below them
static func _add_decks(network, pieces, raised, creeks, scale, bridges, rect, terrain = null):
	var grid = _segment_grid(raised, CELL*scale)
	var links = _links(pieces)
	var edge = DECK_EDGE*scale
	var areas = [ ] if raised.is_empty() else pieces.map(_area_of)
	var below = [ ]
	for i in range(pieces.size()):
		if raised.any(func(piece): return piece.area.intersects(areas[i])):
			below.append(pieces[i])
	below = _segment_grid(below, CELL*scale)
	# Most points only have few junctions nearby
	var crowns = network.junctions.filter(func(junction): return junction.is_raised)
	var boxes = crowns.map(func(junction): return _box(junction.outline))
	var has_room = func(stations, height):
		var outline = PackedVector2Array()
		for corner in [ [ 0, "left" ], [ 0, "right" ], [ 1, "right" ], [ 1, "left" ] ]:
			outline.append(stations[corner[0]].point+stations[corner[0]][corner[1]]*stations[corner[0]].normal)
		return !_is_above_road(outline, height, below, scale)
	var structures = Structures.build(bridges, rect, scale, has_room, func(pier): return _blocks_road(pier, pieces, areas, network.junctions, scale), terrain)
	network.beams = structures.beams
	network.panels = structures.panels
	network.piers = structures.piers
	for piece in raised:
		var near = range(crowns.size()).filter(func(i): return boxes[i].intersects(piece.area)).map(func(i): return crowns[i])
		# Raised tracks are open decks on piers without railings
		var is_rail = piece.level == Railways.LEVEL
		var next_pier = 0.5*PIER_SPACING*scale
		var limits = _deck_range(piece, scale)
		var start = limits[0]
		var end = limits[1]
		var last = null
		var last_index = -1
		for i in range(piece.visible.size()):
			# Roads carry the tracks that lie on them
			if !piece.visible[i] or (piece.level == Railways.LEVEL and piece.embedded[i] == 1) or (!_is_dug(piece) and max(piece.heights[i], piece.heights[i+1]) < 0.02*scale and min(piece.heights[i], piece.heights[i+1]) > -Cuttings.DEEP) or piece.s[i+1] <= start or piece.s[i] >= end:
				continue
			var s = [ max(piece.s[i], start), min(piece.s[i+1], end) ]
			var heights = [ height_at(piece, s[0]), height_at(piece, s[1]) ]
			var quad = _deck_corners(piece, i, s, edge)
			var quad_heights = _deck_heights(piece, i, s, edge)
			# Roads right on the ground need no concrete below them, only sides
			var is_flush = !piece.is_bridge and piece.supports[i] == 1 and piece.supports[i+1] == 1 and Array(quad_heights).max() < FLUSH_HEIGHT*scale and !_opens_ground(piece, i, quad_heights)
			if is_flush:
				quad = _deck_corners(piece, i, s, 0.0)
				quad_heights = _deck_heights(piece, i, s, 0.0)
			var walls = [ ]
			var insets = [ 0.0, 0.0, 0.0, 0.0 ]
			for side in range(2):
				var ends = [ quad[side], 0.5*(quad[side]+quad[side+2]), quad[side+2] ]
				var overlaps = ends.map(func(point): return _deck_overlap(point, 0.5*(heights[0]+heights[1]), [ piece ], grid, near, links, scale))
				var outside = (quad[side]-quad[1-side]).normalized()
				var is_blocking = range(3).any(func(j): return _is_in_lane(ends[j], _surface_height(piece, i, i+1, 0.5*j), piece, below, scale))
				walls.append(!is_rail and !piece.get("is_in_hall", false) and overlaps.max() < INF and !is_blocking and (piece.is_bridge or [ 0, 2 ].any(func(end): return _has_drop(terrain, quad[side+end], quad_heights[side+end], outside, scale))))
				insets[side] = 0.5*overlaps[0]
				insets[side+2] = 0.5*overlaps[2]
			var is_open = _is_above_road(PackedVector2Array([ quad[0], quad[1], quad[3], quad[2] ]), min(heights[0], heights[1]), below, scale) or (piece.is_bridge and min(heights[0], heights[1]) > (DECK_THICKNESS+CREEK_SPACE)*scale and _is_above_creek([ quad[0], quad[1], quad[3], quad[2] ], creeks))
			var deck = { points = PackedVector2Array(quad), heights = quad_heights, walls = walls, insets = insets, ends = [ false, false ], is_bridge = !is_low(piece, i), is_flush = is_flush, is_grounded = !is_open and (!(is_rail or piece.is_bridge or piece.get("is_in_hall", false)) or min(heights[0], heights[1]) < WALL_HEIGHT*scale) }
			# Decks are hollow, so their ends get closed wherever the same kind doesn't continue
			var continues = last != null and last_index == i-1 and last.is_grounded == deck.is_grounded
			deck.ends = [ !continues, true ]
			if continues:
				last.ends[1] = false
			last = deck
			last_index = i
			network.decks.append(deck)
			if piece.is_sunken:
				deck.is_covered = true
				if piece.get("terrain") != null:
					deck.is_below_hill = true
			if (is_rail or piece.is_bridge) and piece.s[i+1] > next_pier and heights[1] > WALL_HEIGHT*scale:
				var width = piece.base_bounds[-1]-piece.base_bounds[0]
				var pier = {
					position = point_at(piece, s[1], 0.5*(piece.base_bounds[0]+piece.base_bounds[-1])), direction = (piece.positions[i+1]-piece.positions[i]).normalized(),
					height = heights[1]-DECK_THICKNESS*scale, width = clamp(0.45*width, PIER_SIZE*scale, 5.0*scale),
				}
				# Piers that would block a road move on to the next free place
				if !structures.spans.any(func(span): return Geometry2D.is_point_in_polygon(pier.position, span)) and !_blocks_road(pier, pieces, areas, network.junctions, scale):
					next_pier = piece.s[i+1]+PIER_SPACING*scale
					pier.height -= _rise_around(terrain, pier)
					network.piers.append(pier)
	for junction in network.junctions:
		if junction.is_raised:
			var is_in_hall = junction.pieces.any(func(piece): return piece.get("is_in_hall", false))
			junction.is_grounded = !_is_above_road(junction.outline, junction.center_height, below, scale) and (!(junction.is_bridge or is_in_hall) or junction.center_height < WALL_HEIGHT*scale)
			junction.is_flush = !junction.is_bridge and junction.pieces.all(func(piece): return !piece.supports.is_empty() and piece.supports[0] == 1) and junction.sides.all(func(side): return Array(side.heights[-1]).max() < FLUSH_HEIGHT*scale) and !(junction.pieces.any(_can_open_ground) and junction.sides.any(func(side): return Array(side.heights[-1]).min() < NEAR_GROUND*scale))
			var box = _box(junction.outline).grow(MAX_CUT*scale)
			var near = range(crowns.size()).filter(func(i): return boxes[i].intersects(box)).map(func(i): return crowns[i])
			for side in junction.sides:
				side.walls = [ ]
				for i in range(side.points.size()-1):
					var middle = 0.5*(side.points[i]+side.points[i+1])
					var height = 0.5*(side.heights[-1][i]+side.heights[-1][i+1])
					var has_drop = junction.is_bridge or _has_drop(terrain, middle, height, (middle-junction.center).normalized(), scale)
					side.walls.append(has_drop and !is_in_hall and [ side.points[i], middle, side.points[i+1] ].all(func(point): return _deck_overlap(point, height, junction.pieces, grid, near, links, scale, junction) < INF))

	for junction in network.junctions:
		junction.erase("pieces")

# Returns how much higher the ground is at the sides of a pier than below its middle, because both ends of its top follow the ground
static func _rise_around(terrain, pier) -> float:
	if terrain == null:
		return 0.0
	var across = 0.5*pier.width*Vector2(-pier.direction.y, pier.direction.x)
	return max(0.0, terrain.drawn_at(pier.position+across)-terrain.drawn_at(pier.position), terrain.drawn_at(pier.position-across)-terrain.drawn_at(pier.position))

# Tells whether somebody could fall down beside the edge of a road, because the side toward a hill needs no railing
static func _has_drop(terrain, edge: Vector2, height: float, outside: Vector2, scale: float) -> bool:
	return terrain == null or terrain.drawn_at(edge)+height-terrain.drawn_at(edge+DROP_REACH*scale*outside) > DROP*scale

# Decks stop where a junction takes over
static func _deck_range(piece, scale: float) -> Array:
	return [ piece.start_cut-0.4*scale if piece.start_cut > 0 else 0.0, piece.length-(piece.end_cut-0.4*scale if piece.end_cut > 0 else 0.0) ]

# Returns the corners of a deck in the order start left, start right, end left and end right
static func _deck_corners(piece, i: int, s: Array, edge: float) -> Array:
	var result = [ ]
	for j in range(2):
		for offset in [ piece.bounds[i+j][0]-edge, piece.bounds[i+j][-1]+edge ]:
			result.append(point_at(piece, s[j], offset))
	return result

static func _deck_heights(piece, i: int, s: Array, edge: float) -> PackedFloat32Array:
	var result = PackedFloat32Array()
	for j in range(2):
		for offset in [ piece.bounds[i+j][0]-edge, piece.bounds[i+j][-1]+edge ]:
			result.append(height_at(piece, s[j], offset))
	return result

# Streets on the way down to a tunnel open the ground wherever one of their edges lies below it
static func _is_dug(piece) -> bool:
	return piece.is_raised and piece.get("elevation") != null and piece.elevation.get("is_dug", false)

# Pass the heights at the edges of the piece between a station and the next one
static func _opens_ground(piece, i: int, edge_heights: PackedFloat32Array) -> bool:
	# Bridges that begin at a tunnel come out of the ground there
	return Cuttings.is_cut(edge_heights if _is_dug(piece) or (piece.is_bridge and _can_open_ground(piece)) else PackedFloat32Array([ piece.heights[i], piece.heights[i+1] ]))

static func _can_open_ground(piece) -> bool:
	return piece.is_raised and (_is_dug(piece) or Cuttings.is_cut(PackedFloat32Array([ piece.heights[0], piece.heights[-1] ])))

# Every tile opens its own ground, also for the streets and junctions that a neighbor draws
static func _open_ground(network, pieces, junctions, nodes, raised, rect, scale, terrain, rooms: Array):
	var openings = [ ]
	var tunnels = rooms.duplicate()
	for piece in raised:
		var limits = _deck_range(piece, scale)
		for i in range(piece.visible.size()):
			if piece.s[i+1] > limits[0] and piece.s[i] < limits[1]:
				var s = [ max(piece.s[i], limits[0]), min(piece.s[i+1], limits[1]) ]
				var quad = _deck_corners(piece, i, s, DECK_EDGE*scale)
				var heights = _deck_heights(piece, i, s, DECK_EDGE*scale)
				if !_opens_ground(piece, i, heights):
					continue
				var outline = PackedVector2Array([ quad[0], quad[1], quad[3], quad[2] ])
				var shape = { points = outline, heights = PackedFloat32Array([ heights[0], heights[1], heights[3], heights[2] ]), edges = [ 0, 1, 2, 3 ] }
				(tunnels if piece.is_sunken else openings).append({ outline = outline, floors = [ shape ] })
	for ref in junctions:
		if rect.grow(MAX_CUT*scale).has_point(nodes[ref]) and junctions[ref].any(func(end): return _can_open_ground(end.piece)):
			var shape = _junction_shape(nodes[ref], junctions[ref], raised, scale)
			if !shape.sides.any(func(side): return Cuttings.is_cut(side.heights[-1])):
				continue
			var outline = PackedVector2Array()
			var heights = PackedFloat32Array()
			for side in shape.sides:
				outline.append_array(side.points)
				heights.append_array(side.heights[-1])
			var floors = [ ]
			for i in range(outline.size()):
				var next = (i+1)%outline.size()
				floors.append({ points = PackedVector2Array([ shape.center, outline[i], outline[next] ]), heights = PackedFloat32Array([ shape.center_height, heights[i], heights[next] ]), edges = [ 1 ] })
			(tunnels if shape.is_covered else openings).append({ outline = outline, floors = floors })
	# Garages on a slope bring their own walls and floors
	for garage in network.garages:
		if garage.is_level:
			openings.append({ outline = garage.outline, floors = [ ] })
	var cuttings = Cuttings.build(openings, tunnels, rect, scale, INF if terrain == null else (Cuttings.ROOM+Cuttings.WALL_OVERLAP)*scale)
	network.ground = cuttings.ground
	network.cutting_walls = cuttings.walls
	network.openings = openings.map(func(area): return area.outline)

# Lists the pieces that meet at every node
static func _links(pieces) -> Dictionary:
	var links = { }
	for piece in pieces:
		for ref in piece.refs:
			if !links.has(ref):
				links[ref] = [ ]
			links[ref].append(piece)
	return links

# Tells whether cars can get from one of the pieces to one of the others close to a point, because bridges that only pass each other keep their walls
static func _joins_near(point, from: Array, to: Array, links, scale) -> bool:
	var reached = from.duplicate()
	var next = 0
	while next < reached.size():
		var piece = reached[next]
		next += 1
		if to.any(func(other): return is_same(other, piece)):
			return true
		for i in range(piece.refs.size()):
			if links.has(piece.refs[i]) and links[piece.refs[i]].size() > 1 and piece.points[i].distance_to(point) < JOIN_REACH*scale:
				for other in links[piece.refs[i]]:
					if !reached.any(func(known): return is_same(known, other)):
						reached.append(other)
	return false

# Checks for roads and paths that need an opening below a deck or junction
static func _is_above_road(outline: PackedVector2Array, height, below, scale) -> bool:
	var box = _box(outline)
	var from = Vector2i((box.position/(CELL*scale)).floor())
	var to = Vector2i((box.end/(CELL*scale)).floor())
	var checked = { }
	for x in range(from.x, to.x+1):
		for y in range(from.y, to.y+1):
			for entry in below.get(Vector2i(x, y), [ ]):
				var piece = entry[0]
				var i = entry[1]
				if checked.has(entry) or max(piece.heights[i], piece.heights[i+1]) > height-DECK_THICKNESS*scale:
					continue
				checked[entry] = true
				var strip = PackedVector2Array()
				for corner in [ [ i, 0 ], [ i, -1 ], [ i+1, -1 ], [ i+1, 0 ] ]:
					strip.append(piece.positions[corner[0]]+piece.bounds[corner[0]][corner[1]]*piece.offsets[corner[0]])
				if !Geometry2D.intersect_polygons(outline, strip).is_empty():
					return true
	return false

static func _box(points: PackedVector2Array) -> Rect2:
	var box = Rect2(points[0], Vector2.ZERO)
	for point in points:
		box = box.expand(point)
	return box

static func _is_above_creek(outline, creeks) -> bool:
	return creeks.any(func(strip): return !Geometry2D.intersect_polygons(PackedVector2Array(outline), strip).is_empty())

# Lists the pieces and segments whose deck may reach into each cell
static func _segment_grid(raised, cell: float) -> Dictionary:
	var grid = { }
	for piece in raised:
		for i in range(piece.positions.size()-1):
			var width = max(-piece.bounds[i][0], piece.bounds[i][-1], -piece.bounds[i+1][0], piece.bounds[i+1][-1])
			var area = Rect2(piece.positions[i], Vector2.ZERO).expand(piece.positions[i+1]).grow(width)
			var from = Vector2i((area.position/cell).floor())
			var to = Vector2i((area.end/cell).floor())
			for x in range(from.x, to.x+1):
				for y in range(from.y, to.y+1):
					var key = Vector2i(x, y)
					if !grid.has(key):
						grid[key] = [ ]
					grid[key].append([ piece, i ])
	return grid

# Gives footways that overlap different orders, and roads.gd draws every order at a height of its own
static func _order_footways(pieces, scale):
	var footways = pieces.filter(func(piece): return piece.level == PATH and piece.visible.has(1))
	for i in range(footways.size()):
		footways[i].id = i
	var grid = _segment_grid(footways, CELL*scale)
	var overlaps = { }
	for cell in grid.values():
		for i in range(cell.size()):
			for j in range(i):
				var a = cell[i][0]
				var b = cell[j][0]
				if is_same(a, b) or a.surface != b.surface or overlaps.get(a.id, { }).has(b.id):
					continue
				if _segments_overlap(a, cell[i][1], b, cell[j][1], 0.5*scale):
					for pair in [ [ a, b ], [ b, a ] ]:
						if !overlaps.has(pair[0].id):
							overlaps[pair[0].id] = { }
						overlaps[pair[0].id][pair[1].id] = pair[1]
	for piece in footways:
		var taken = overlaps.get(piece.id, { }).values().map(func(other): return other.get("order", -1))
		var free = range(FOOTWAY_ORDERS).filter(func(order): return !taken.has(order))
		piece.order = free[0] if !free.is_empty() else FOOTWAY_ORDERS-1
	for piece in footways:
		piece.erase("id")

static func _segments_overlap(a, i: int, b, j: int, reach: float) -> bool:
	if a.visible[i] == 0 or b.visible[j] == 0 or abs(a.heights[i]-b.heights[j]) > reach and abs(a.heights[i+1]-b.heights[j+1]) > reach:
		return false
	var closest = Geometry2D.get_closest_points_between_segments(a.positions[i], a.positions[i+1], b.positions[j], b.positions[j+1])
	return closest[0].distance_to(closest[1]) < 0.5*(a.bounds[i][-1]-a.bounds[i][0]+b.bounds[j][-1]-b.bounds[j][0])

static func _area_of(piece) -> Rect2:
	var area = Rect2(piece.positions[0], Vector2.ZERO)
	for p in piece.positions:
		area = area.expand(p)
	return area.grow(piece.base_bounds[-1]-piece.base_bounds[0])

# Checks the whole footprint of a pier against everything that passes below its top
static func _blocks_road(pier, pieces, areas, junctions, scale) -> bool:
	var margin = PIER_MARGIN*scale
	var along = (0.5*PIER_SIZE*scale+margin)*pier.direction
	var across = (0.5*pier.width+margin)*_normal(pier.direction)
	var corners = PackedVector2Array([ pier.position-along-across, pier.position+along-across, pier.position+along+across, pier.position-along+across ])
	var reach = along.length()+across.length()
	for junction in junctions:
		if (!junction.is_raised or junction.center_height < pier.height-scale) and !Geometry2D.intersect_polygons(corners, junction.outline).is_empty():
			return true
	for i in range(pieces.size()):
		var piece = pieces[i]
		if !areas[i].grow(reach).has_point(pier.position) or _height_near(piece, pier.position) > pier.height-0.5*scale:
			continue
		for j in range(piece.positions.size()-1):
			if Geometry2D.get_closest_point_to_segment(pier.position, piece.positions[j], piece.positions[j+1]).distance_to(pier.position) > reach+piece.base_bounds[-1]-piece.base_bounds[0]:
				continue
			var strip = PackedVector2Array()
			for corner in [ [ j, 0 ], [ j+1, 0 ], [ j+1, -1 ], [ j, -1 ] ]:
				strip.append(piece.positions[corner[0]]+piece.bounds[corner[0]][corner[1]]*piece.offsets[corner[0]])
			if !Geometry2D.intersect_polygons(corners, strip).is_empty():
				return true
	return false

static func _height_near(piece, point) -> float:
	var nearest = INF
	var height = 0.0
	for i in range(piece.positions.size()):
		var distance = point.distance_squared_to(piece.positions[i])
		if distance < nearest:
			nearest = distance
			height = piece.heights[i]
	return height

# True where the side of a deck opens to another road or junction at the same height
# Returns how far a point lies inside a deck that only passes by and shares its wall in the middle, or infinity where no wall belongs
static func _deck_overlap(point, height, own: Array, grid, junctions, links, scale, own_junction = null) -> float:
	for junction in junctions:
		if junction.is_raised and !is_same(junction, own_junction) and abs(junction.center_height-height) < 1.5*scale and Geometry2D.is_point_in_polygon(point, junction.outline) and _joins_near(point, own, junction.pieces, links, scale):
			return INF
	var result = 0.0
	for entry in grid.get(Vector2i((point/(CELL*scale)).floor()), [ ]):
		var piece = entry[0]
		var i = entry[1]
		if own_junction == null and is_same(piece, own[0]):
			continue
		var along = piece.positions[i+1]-piece.positions[i]
		var t = (point-piece.positions[i]).dot(along)/along.length_squared()
		if t >= 0 and t <= 1 and abs(lerp(piece.heights[i], piece.heights[i+1], t)-height) < 1.5*scale:
			var across = (point-piece.positions[i]).dot(_normal(along.normalized()))
			var depth = min(across-piece.bounds[i][0], piece.bounds[i][-1]-across)
			if depth <= 0 or own_junction != null and depth < SEAM*scale and own.any(func(other): return is_same(other, piece)):
				continue
			if depth > MAX_SHARED*scale or _joins_near(point, own, [ piece ], links, scale) or _shares_wall_of(own[0], piece):
				return INF
			result = max(result, depth)
	return result

# Tells whether a railing at the edge of a road would stand in a lane of another one, also when that one runs on the ground
static func _is_in_lane(point, height, own, grid, scale) -> bool:
	for entry in grid.get(Vector2i((point/(CELL*scale)).floor()), [ ]):
		var piece = entry[0]
		var i = entry[1]
		if is_same(piece, own) or piece.level != ROAD:
			continue
		var along = piece.positions[i+1]-piece.positions[i]
		var t = (point-piece.positions[i]).dot(along)/along.length_squared()
		var above = height-_surface_height(piece, i, i+1, t)
		if t < 0 or t > 1 or above < -1.0*scale or above > 2.5*scale:
			continue
		var edges = _travel_range(piece)
		var across = (point-piece.positions[i]).dot(_normal(along.normalized()))
		if across > lerp(piece.bounds[i][edges.x], piece.bounds[i+1][edges.x], t)+LANE_MARGIN*scale and across < lerp(piece.bounds[i][edges.y], piece.bounds[i+1][edges.y], t)-LANE_MARGIN*scale:
			return true
	return false

# Picks which of two overlapping decks draws the wall between them, and every tile decides the same
static func _shares_wall_of(piece, other) -> bool:
	if piece.level != other.level:
		return piece.level < other.level
	if piece.lanes.size() != other.lanes.size():
		return piece.lanes.size() < other.lanes.size()
	return str(piece.refs) < str(other.refs)
