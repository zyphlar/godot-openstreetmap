extends RefCounted

# Keeps paths passable where they meet something that lies a little higher. Call open on a network with decks before its pieces lose their refs, and platforms.gd draws the ramps

# These are in meters. Everything higher than LOW and lower than HEAD above a path stands in the way of people
const STEP = 0.5
const LOW = 0.12
const HEAD = 1.8
const SLOPE = 0.4
# Ramps on stairs are at least this much steeper than the stairs below them, and end somewhere
const EXTRA_SLOPE = 0.15
# Ramps end this far above what is there already
const MARGIN = 0.03
const CELL = 12.0
# Railings open for a path whose height differs by less than this
const WALL_REACH = 1.2
# Paths reach this far past their ends, because railings often stand right there
const OVERLAP = 0.8
# People need this much room on both sides of the middle of a path
const BODY_ROOM = 0.6
const ROUNDS = 3
const PATH = 0

# Adds ramps to the network as triangles with heights above the ground, and opens the railings of its decks
static func open(network: Dictionary, pieces: Array, scale: float):
	network.ramps = PackedVector3Array()
	var raised = pieces.filter(func(piece): return piece.is_raised)
	if raised.is_empty():
		return
	var grid = _make_grid(raised, CELL*scale)
	var ways = [ ]
	for piece in pieces:
		if piece.level == PATH and !piece.is_sunken:
			var samples = _sample(piece, grid, network.junctions, scale)
			if !samples.is_empty():
				ways.append({ piece = piece, samples = samples })
	# Short paths pass the height at their ends on to the next one
	var nodes = { }
	for round in range(ROUNDS):
		for way in ways:
			_climb(way, nodes, scale)
	var decks = _deck_grid(network, CELL*scale)
	for way in ways:
		_add_ramps(network.ramps, way, scale)
		_open_walls(way.samples, decks, scale)

# Loading the network from here would make a circle, and this does the same as its slant_at
static func _slant_at(piece, i: int, t: float, p: Vector2) -> float:
	return load("res://addons/openstreetmap/road_network.gd").slant_at(piece, i, t, p)

static func _make_grid(pieces: Array, cell: float) -> Dictionary:
	var grid = { }
	for piece in pieces:
		for i in range(piece.positions.size()-1):
			if max(piece.heights[i], piece.heights[i+1]) <= 0.0:
				continue
			var reach = max(abs(piece.bounds[i][0]), abs(piece.bounds[i][-1]))
			_add_to_grid(grid, Rect2(piece.positions[i], Vector2.ZERO).expand(piece.positions[i+1]).grow(reach), cell, [ piece, i ])
	return grid

static func _add_to_grid(grid: Dictionary, box: Rect2, cell: float, entry):
	for x in range(floori(box.position.x/cell), floori(box.end.x/cell)+1):
		for y in range(floori(box.position.y/cell), floori(box.end.y/cell)+1):
			grid.get_or_add(Vector2i(x, y), [ ]).append(entry)

# Returns the highest surface of other roads and paths that stands in the way at a point, or the given height
static func _surface_at(p: Vector2, height: float, piece, grid: Dictionary, junctions: Array, scale: float) -> float:
	var result = height
	for entry in grid.get(Vector2i((p/(CELL*scale)).floor()), [ ]):
		var other = entry[0]
		var i = entry[1]
		if is_same(other, piece):
			continue
		var from = other.positions[i]
		var along = other.positions[i+1]-from
		var t = (p-from).dot(along)/max(along.length_squared(), 0.0001)
		if t < 0.0 or t > 1.0:
			continue
		var offset = (p-from-t*along).dot(other.offsets[i].normalized())
		if offset < lerp(other.bounds[i][0], other.bounds[i+1][0], t) or offset > lerp(other.bounds[i][-1], other.bounds[i+1][-1], t):
			continue
		var top = lerp(other.heights[i], other.heights[i+1], t)+_slant_at(other, i, t, p)
		if top > height+LOW*scale and top < height+HEAD*scale:
			result = max(result, top)
	for junction in junctions:
		if junction.is_raised and junction.center_height > height+LOW*scale and junction.center_height < height+HEAD*scale and junction.center.distance_to(p) < 30.0*scale and Geometry2D.is_point_in_polygon(p, junction.outline):
			result = max(result, junction.center_height)
	return result

# Lists places along a path with its height, the top of what is there and the height that people walk at
static func _sample(piece, grid: Dictionary, junctions: Array, scale: float) -> Array:
	var result = [ ]
	for i in range(piece.positions.size()-1):
		var count = maxi(1, ceili(piece.positions[i].distance_to(piece.positions[i+1])/(STEP*scale)))
		for j in range(count+(1 if i == piece.positions.size()-2 else 0)):
			var t = float(j)/count
			var p = piece.positions[i].lerp(piece.positions[i+1], t)
			var height = lerp(piece.heights[i], piece.heights[i+1], t)+_slant_at(piece, i, t, p)
			var offsets = piece.offsets[i].lerp(piece.offsets[i+1], t)
			var top = _surface_at(p, height, piece, grid, junctions, scale)
			result.append({ position = p, height = height, top = top, walk = top, is_visible = piece.visible[i] == 1, sides = [ p+lerp(piece.bounds[i][0], piece.bounds[i+1][0], t)*offsets, p+lerp(piece.bounds[i][-1], piece.bounds[i+1][-1], t)*offsets ] })
	return result

static func _climb(way: Dictionary, nodes: Dictionary, scale: float):
	var samples = way.samples
	var refs = [ way.piece.refs[0], way.piece.refs[-1] ]
	for end in range(2):
		var sample = samples[-end]
		# Paths far below only share a node with stairs or a wrong map
		if nodes.has(refs[end]) and nodes[refs[end]] < sample.top+HEAD*scale:
			sample.walk = max(sample.walk, nodes[refs[end]])
	for order in [ range(1, samples.size()), range(samples.size()-2, -1, -1) ]:
		for i in order:
			var before = samples[i-1 if order[0] == 1 else i+1]
			var distance = before.position.distance_to(samples[i].position)
			samples[i].walk = max(samples[i].walk, before.walk-max(SLOPE*distance, before.height-samples[i].height+EXTRA_SLOPE*distance))
	for end in range(2):
		nodes[refs[end]] = max(nodes.get(refs[end], -INF), samples[-end].walk)

static func _add_ramps(faces: PackedVector3Array, way: Dictionary, scale: float):
	var samples = way.samples
	var is_ramp = samples.map(func(sample): return sample.walk > sample.top+MARGIN*scale)
	for i in range(samples.size()-1):
		if !samples[i].is_visible or !(is_ramp[i] or is_ramp[i+1]):
			continue
		var corners = [ [ i, 0 ], [ i, 1 ], [ i+1, 1 ], [ i+1, 0 ] ].map(func(corner): var p = samples[corner[0]].sides[corner[1]]; return Vector3(p.x, samples[corner[0]].walk+MARGIN*scale, p.y))
		var feet = [ i, i, i+1, i+1 ].map(func(k): return samples[k].top-0.1*scale)
		_add_quad(faces, corners[0], corners[1], corners[2], corners[3], Vector3.UP)
		for side in [ [ 0, 3 ], [ 1, 2 ] ]:
			var a = corners[side[0]]
			var b = corners[side[1]]
			var out = a-corners[side[0]+(1 if side[0] == 0 else -1)]
			_add_quad(faces, a, b, Vector3(b.x, feet[side[1]], b.z), Vector3(a.x, feet[side[0]], a.z), out)

static func _add_quad(faces: PackedVector3Array, a: Vector3, b: Vector3, c: Vector3, d: Vector3, normal: Vector3):
	for corners in [ [ a, b, c ], [ a, c, d ] ]:
		if (corners[1]-corners[0]).cross(corners[2]-corners[0]).dot(normal) > 0.0:
			corners.reverse()
		faces.append_array(corners)

# Lists the railings with the place that tells whether they stand
static func _deck_grid(network: Dictionary, cell: float) -> Dictionary:
	var grid = { }
	for deck in network.decks:
		for side in range(2):
			if deck.walls[side]:
				_add_wall(grid, cell, deck.walls, side, deck.points[side], deck.points[side+2], deck.heights[side], deck.heights[side+2])
	for junction in network.junctions:
		for side in junction.get("sides", [ ]):
			for i in range(side.get("walls", [ ]).size()):
				if side.walls[i]:
					_add_wall(grid, cell, side.walls, i, side.points[i], side.points[i+1], side.heights[-1][i], side.heights[-1][i+1])
	return grid

static func _add_wall(grid: Dictionary, cell: float, walls: Array, index: int, from: Vector2, to: Vector2, from_height: float, to_height: float):
	_add_to_grid(grid, Rect2(from, Vector2.ZERO).expand(to), cell, { walls = walls, index = index, from = from, to = to, heights = [ from_height, to_height ] })

static func _open_walls(samples: Array, grid: Dictionary, scale: float):
	for i in range(samples.size()-1):
		var from = samples[i].position
		var to = samples[i+1].position
		var ahead = (to-from).normalized()
		if i == 0:
			from -= OVERLAP*scale*ahead
		if i == samples.size()-2:
			to += OVERLAP*scale*ahead
		var across = BODY_ROOM*scale*ahead.orthogonal()
		var cells = { }
		for p in [ from-across, from+across, to-across, to+across ]:
			cells[Vector2i((p/(CELL*scale)).floor())] = true
		for cell in cells:
			for wall in grid.get(cell, [ ]):
				if !wall.walls[wall.index]:
					continue
				for side in [ -1, 0, 1 ]:
					var place = Geometry2D.segment_intersects_segment(from+side*across, to+side*across, wall.from, wall.to)
					if place == null:
						continue
					var base = lerp(wall.heights[0], wall.heights[1], wall.from.distance_to(place)/max(wall.from.distance_to(wall.to), 0.001))
					if abs(base-samples[i].walk) < WALL_REACH*scale:
						wall.walls[wall.index] = false
						break
