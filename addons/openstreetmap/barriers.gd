extends MeshInstance3D

# Finds the mapped fences, walls, hedges and other barriers of a tile and draws them. collider.gd makes them solid

const Shapes = preload("res://addons/openstreetmap/shapes.gd")
const Network = preload("res://addons/openstreetmap/road_network.gd")
const Heights = preload("res://addons/openstreetmap/thirdparty/osm2world/heights.gd")

@export var material : Material

# The numbers match the patterns in barriers.gdshader
enum { PLAIN, MESH, BARS, BOARDS, BRICK, STONE, HEDGE, RAIL, ROPE, PICKET }

const GRAY = Color(0.56, 0.58, 0.58)
const BLACK = Color(0.1, 0.1, 0.11)
const WOOD = Color(0.46, 0.34, 0.23)
const CONCRETE = Color(0.63, 0.62, 0.58)
const RED = Color(0.48, 0.25, 0.19)
const ROCK = Color(0.5, 0.48, 0.45)
const LEAF = Color(0.17, 0.3, 0.11)

# Heights and thicknesses are in meters. Barriers without thickness are flat
const KINDS = {
	"fence": { pattern = MESH, height = 1.6, thickness = 0.0, color = GRAY },
	"wall": { pattern = PLAIN, height = 1.8, thickness = 0.25, color = CONCRETE },
	"city_wall": { pattern = STONE, height = 5.0, thickness = 1.2, color = ROCK },
	"retaining_wall": { pattern = PLAIN, height = 0.6, thickness = 0.3, color = CONCRETE },
	"hedge": { pattern = HEDGE, height = 1.4, thickness = 0.8, color = LEAF },
	"jersey_barrier": { pattern = PLAIN, height = 0.82, thickness = 0.4, color = CONCRETE },
	"guard_rail": { pattern = RAIL, height = 0.75, thickness = 0.0, color = GRAY },
	"handrail": { pattern = BARS, height = 1.0, thickness = 0.0, color = GRAY },
	"cable_barrier": { pattern = ROPE, height = 0.8, thickness = 0.0, color = GRAY },
	"chain": { pattern = ROPE, height = 0.7, thickness = 0.0, color = GRAY },
	"rope": { pattern = ROPE, height = 0.8, thickness = 0.0, color = WOOD },
}
# Values of fence_type, wall and material change the look
const STYLES = {
	"metal": { pattern = BARS, color = BLACK }, "railing": { pattern = BARS, color = BLACK }, "bars": { pattern = BARS, color = BLACK }, "metal_bars": { pattern = BARS, color = BLACK },
	"wood": { pattern = BOARDS, color = WOOD }, "slatted": { pattern = BOARDS, color = WOOD }, "panel": { pattern = BOARDS, color = WOOD }, "vinyl": { pattern = BOARDS, color = Color(0.85, 0.85, 0.83) }, "plastic": { pattern = BOARDS, color = Color(0.85, 0.85, 0.83) },
	"picket": { pattern = PICKET, color = Color(0.88, 0.88, 0.86), height = 1.0 }, "split_rail": { pattern = ROPE, color = WOOD, height = 1.1 }, "pole": { pattern = ROPE, color = WOOD, height = 1.1 }, "wire": { pattern = ROPE, color = GRAY, height = 1.2 }, "barbed_wire": { pattern = ROPE, color = GRAY, height = 1.3 },
	"brick": { pattern = BRICK, color = RED }, "stone": { pattern = STONE, color = ROCK }, "dry_stone": { pattern = STONE, color = ROCK }, "concrete": { pattern = PLAIN, color = CONCRETE }, "noise_barrier": { pattern = PLAIN, color = CONCRETE, height = 4.0 }, "seawall": { pattern = PLAIN, color = CONCRETE, height = 0.8 },
}
# Fences and rails of solid material still need a flat look that suits them
const FLAT = [ MESH, BARS, BOARDS, RAIL, ROPE, PICKET ]
# Points on a barrier that open it, with the width of the gap in meters
const OPENINGS = { "gate": 3.4, "lift_gate": 5.0, "swing_gate": 5.0, "sliding_gate": 6.0, "entrance": 2.0, "kissing_gate": 1.6, "turnstile": 1.6, "stile": 1.2, "cattle_grid": 4.0, "bump_gate": 4.0, "bollard": 2.0, "cycle_barrier": 2.0, "block": 3.0 }
# Points that stand on their own get one of these
const POSTS = { "bollard": "bollard", "rising_bollard": "bollard", "block": "block", "jersey_barrier": "block", "planter": "block" }
const BOLLARD_SPACING = 1.6
# Meters between the checks for roads, which make gaps, and the distance kept from them
const STEP = 0.6
const ROAD_GAP = 0.4
# Half of the width that stays open where a barrier runs along a path
const BODY_ROOM = 0.6
# Roads this far above or below the ground pass a barrier without a gap
const LEVEL_HEIGHT = 2.5
# Shorter remains disappear
const SHORTEST = 0.8
# Barriers follow hills in parts of this length
const PART = 4.0
# Cars need something this thick and high to bump into
const SOLID_THICKNESS = 0.24
const SOLID_HEIGHT = 0.8
# Only tiles this close to the center show their barriers, in units
const REACH = 380.0

var is_near = true

# Returns lines and single posts in tile units, with openings for roads, paths and everything in OPENINGS
static func find(network: Dictionary, ways: Dictionary, nodes: Dictionary, node_tags: Dictionary, rect: Rect2, scale: float, buildings: Array) -> Dictionary:
	var result = { lines = [ ], posts = [ ] }
	var cell = 12.0*scale
	var grid = null
	for id in ways:
		var way = ways[id]
		var kind = way.tags.get("barrier", "")
		if !(KINDS.has(kind) or kind in [ "bollard", "block" ]) or !_is_on_ground(way.tags) or way.refs.size() < 2:
			continue
		var refs = way.refs
		var points = Network._points(refs, nodes)
		if points.size() < 2 or !rect.intersects(Network._box(points).grow(0.01)):
			continue
		if grid == null:
			grid = Network._segment_grid(network.pieces, cell)
		var box = Network._box(points)
		var houses = buildings.filter(func(building): return building.bottom < 2.0*scale and Network._box(building.points).intersects(box, true))
		var gates = [ ]
		for ref in refs:
			var opening = node_tags.get(ref, { }).get("barrier", "")
			if OPENINGS.has(opening) and nodes.has(ref):
				gates.append([ nodes[ref], 0.5*OPENINGS[opening]*scale ])
		var parts = _cut(points, func(p, along): return !_is_free(p, along, gates, grid, cell, network, houses, scale), scale)
		for part in parts:
			for clipped in Geometry2D.intersect_polyline_with_polygon(part, PackedVector2Array([ rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y) ])):
				if KINDS.has(kind):
					result.lines.append(_make_line(way.tags, kind, clipped))
				else:
					for p in _spread(clipped, BOLLARD_SPACING*scale):
						result.posts.append({ kind = POSTS[kind], position = p })
	for id in node_tags:
		var kind = node_tags[id].get("barrier", "")
		if POSTS.has(kind) and nodes.has(id) and rect.has_point(nodes[id]) and _is_on_ground(node_tags[id]):
			if grid == null:
				grid = Network._segment_grid(network.pieces, cell)
			# Traffic would run into posts between its lanes
			if !_is_on_lanes(nodes[id], grid, cell, network, scale):
				result.posts.append({ kind = POSTS[kind], position = nodes[id] })
	return result

static func _is_on_ground(tags: Dictionary) -> bool:
	return int(tags.get("layer", "0")) == 0 and int(tags.get("level", "0")) == 0 and tags.get("bridge", "no") == "no" and tags.get("tunnel", "no") == "no" and !(tags.get("location", "") in [ "underground", "roof", "rooftop" ])

static func _make_line(tags: Dictionary, kind: String, points: PackedVector2Array) -> Dictionary:
	var result = { points = points }
	result.merge(KINDS[kind])
	for key in [ "material", "wall", "fence_type" ]:
		var style = STYLES.get(tags.get(key, ""))
		if style != null and !(key == "material" and kind in [ "guard_rail", "chain", "rope", "handrail" ]):
			result.merge(style, true)
	if result.thickness == 0.0 and !(result.pattern in FLAT):
		result.thickness = 0.15
	elif result.thickness > 0.0 and result.pattern in FLAT:
		result.pattern = PLAIN
	if tags.has("colour"):
		result.color = Color.from_string(tags.colour, result.color)
	var height = Heights.parse_length(tags.get("height", ""))
	if height != null and height > 0.2:
		result.height = min(height, 12.0)
	return result

# Returns the parts of a line between its gaps
static func _cut(points: PackedVector2Array, is_gap: Callable, scale: float) -> Array:
	var result = [ ]
	var part = PackedVector2Array()
	for i in range(points.size()-1):
		var from = points[i]
		var to = points[i+1]
		var length = from.distance_to(to)
		if length < 0.001:
			continue
		var along = (to-from)/length
		var steps = max(1, ceili(length/(STEP*scale)))
		for j in range(steps):
			var a = from.lerp(to, float(j)/steps)
			var b = from.lerp(to, float(j+1)/steps)
			if is_gap.call(0.5*(a+b), along):
				if part.size() > 1:
					result.append(part)
				part = PackedVector2Array()
				continue
			if part.is_empty():
				part.append(a)
			# Straight parts only need their ends
			if j > 0 and part.size() > 1:
				part[-1] = b
			else:
				part.append(b)
	if part.size() > 1:
		result.append(part)
	return result.filter(func(line): return Network._distances(line)[-1] > SHORTEST*scale)

static func _is_free(p: Vector2, along: Vector2, gates: Array, grid: Dictionary, cell: float, network: Dictionary, houses: Array, scale: float) -> bool:
	if gates.any(func(gate): return gate[0].distance_to(p) < gate[1]):
		return false
	for entry in grid.get(Vector2i((p/cell).floor()), [ ]):
		var place = _place_on(entry, p, scale)
		if place == null:
			continue
		var piece = entry[0]
		# Barriers beside a road may stand on its sidewalk, and the ones that cross it leave out everything
		if abs(place.along.dot(along)) > 0.8:
			if piece.level > Network.PATH and place.offset > place.lanes.x and place.offset < place.lanes.y:
				return false
			# People need the middle of a path
			if piece.level == Network.PATH and abs(place.offset-0.5*(place.edges.x+place.edges.y)) < BODY_ROOM*scale:
				return false
		elif place.offset > place.edges.x-ROAD_GAP*scale and place.offset < place.edges.y+ROAD_GAP*scale:
			return false
	if _is_in_junction(p, network, scale):
		return false
	return !network.tunnel_areas.any(func(area): return Geometry2D.is_point_in_polygon(p, area)) and !houses.any(func(house): return Geometry2D.is_point_in_polygon(p, house.points) and !_is_near_edge(p, house.points, 0.3*scale))

static func _is_on_lanes(p: Vector2, grid: Dictionary, cell: float, network: Dictionary, scale: float) -> bool:
	for entry in grid.get(Vector2i((p/cell).floor()), [ ]):
		var place = _place_on(entry, p, scale)
		if place != null and entry[0].level > Network.PATH and place.offset > place.lanes.x and place.offset < place.lanes.y:
			return true
	return _is_in_junction(p, network, scale)

static func _is_in_junction(p: Vector2, network: Dictionary, scale: float) -> bool:
	return network.junctions.any(func(junction): return abs(junction.get("center_height", 0.0)) < LEVEL_HEIGHT*scale and Geometry2D.is_point_in_polygon(p, junction.outline))

static func _is_near_edge(p: Vector2, polygon: PackedVector2Array, distance: float) -> bool:
	return range(polygon.size()).any(func(i): return Geometry2D.get_closest_point_to_segment(p, polygon[i-1], polygon[i]).distance_to(p) < distance)

# Returns where a point lies across a segment of a road, or null beside its ends and for roads on another level
static func _place_on(entry: Array, p: Vector2, scale: float):
	var piece = entry[0]
	var i = entry[1]
	var from = piece.positions[i]
	var along = piece.positions[i+1]-from
	if along.length_squared() < 0.0001:
		return null
	var t = (p-from).dot(along)/along.length_squared()
	if t < 0.0 or t > 1.0 or abs(lerp(piece.heights[i], piece.heights[i+1], t)) > LEVEL_HEIGHT*scale:
		return null
	var at = func(edge): return lerp(piece.bounds[i][edge], piece.bounds[i+1][edge], t)
	along = along.normalized()
	return { along = along, offset = (p-from).dot(Network._normal(along)), edges = Vector2(at.call(0), at.call(-1)), lanes = Vector2(at.call(piece.roadway.x), at.call(piece.roadway.y)) }

static func _spread(points: PackedVector2Array, spacing: float) -> Array:
	var distances = Network._distances(points)
	var count = max(1, roundi(distances[-1]/spacing))
	var result = [ ]
	for i in range(count+1):
		var s = distances[-1]*i/count
		var j = clampi(distances.bsearch(s)-1, 0, points.size()-2)
		result.append(points[j].lerp(points[j+1], inverse_lerp(distances[j], distances[j+1], s)))
	return result

# Returns points that are close enough together to follow the ground, with the sideways direction and the distance along the line of each
static func _follow(line: Dictionary, scale: float) -> Array:
	var points = line.points
	var is_closed = points[0].distance_to(points[-1]) < 0.01
	var result = [ ]
	var distance = 0.0
	for i in range(points.size()-1):
		var length = points[i].distance_to(points[i+1])
		var steps = max(1, ceili(length/(PART*scale)))
		for j in range(steps+(1 if i == points.size()-2 else 0)):
			var side = Network._normal((points[i+1]-points[i]).normalized())
			if j == 0 or j == steps:
				var before = points[i-1]-points[i] if i > 0 else points[-2]-points[0] if is_closed else points[i]-points[i+1]
				var after = points[i+1]-points[i]
				if j == steps:
					before = points[i]-points[i+1]
					after = points[1]-points[0] if is_closed else -before
				var sum = Network._normal(-before.normalized())+Network._normal(after.normalized())
				# Sharp corners don't get longer than this
				side = sum/max(sum.length_squared()/2.0, 0.5) if sum.length() > 0.1 else side
			result.append([ points[i].lerp(points[i+1], float(j)/steps), side, distance+length*j/steps ])
		distance += length
	return result

func update_data(data):
	show_built(build(data))

func show_built(built):
	mesh = built
	visible = is_near

func set_center(p: Vector2):
	is_near = p.distance_to(p.clamp(Vector2.ZERO, osm.TILE_SIZE*Vector2.ONE)) < REACH
	visible = is_near

# Tiles call this outside the main thread, so it only returns the mesh
func build(data) -> Mesh:
	var barriers = data.road_network.barriers
	var scale = data.road_network.scale
	var shapes = Shapes.new()
	for line in barriers.lines:
		var places = _follow(line, scale)
		var up = Vector3(0, line.height*scale, 0)
		shapes.color = line.color
		shapes.uv2 = Vector2(line.pattern, line.height)
		for i in range(places.size()-1):
			_add_part(shapes, line, places[i], places[i+1], data.terrain, up, scale)
		if line.thickness > 0.0:
			for i in [ 0, -1 ]:
				var edges = _edges(places[i], line, data.terrain, scale)
				var outward = Vector3(places[0][0].x-places[1][0].x, 0, places[0][0].y-places[1][0].y) if i == 0 else Vector3(places[-1][0].x-places[-2][0].x, 0, places[-1][0].y-places[-2][0].y)
				_add_quad(shapes, [ edges[0], edges[1], edges[1]+up, edges[0]+up ], outward.normalized(), Vector2(0, line.thickness), Vector2(0, line.height))
	shapes.uv2 = Vector2.ZERO
	for post in barriers.posts:
		shapes.frame = Transform3D(Basis().scaled(scale*Vector3.ONE), Vector3(post.position.x, data.terrain.ground_at(post.position), post.position.y))
		if post.kind == "bollard":
			shapes.color = BLACK
			shapes.add_tube([ Vector3(0, -0.2, 0), Vector3(0, 0.95, 0) ], [ 0.08, 0.08 ], 6)
		else:
			shapes.color = CONCRETE
			shapes.add_box(Vector3(0, 0.3, 0), Vector3(1.0, 0.8, 0.6))
	return shapes.commit(material)

# Flat barriers show both sides of one face
static func _add_part(shapes, line, a: Array, b: Array, terrain, up: Vector3, scale: float):
	var along = Vector2(a[2], b[2])/scale
	var from = _edges(a, line, terrain, scale)
	var to = _edges(b, line, terrain, scale)
	var side = Network._normal((b[0]-a[0]).normalized())
	var right = Vector3(side.x, 0, side.y)
	if line.thickness == 0.0:
		_add_quad(shapes, [ from[0], to[0], to[0]+up, from[0]+up ], right, along, Vector2(0, line.height))
		return
	_add_quad(shapes, [ from[0], to[0], to[0]+up, from[0]+up ], -right, along, Vector2(0, line.height))
	_add_quad(shapes, [ from[1], to[1], to[1]+up, from[1]+up ], right, along, Vector2(0, line.height))
	_add_quad(shapes, [ from[0]+up, to[0]+up, to[1]+up, from[1]+up ], Vector3.UP, along, Vector2(0, line.thickness))

# Returns the left and right foot of a barrier, a little below the ground
static func _edges(place: Array, line, terrain, scale: float) -> Array:
	return [ -0.5, 0.5 ].map(func(part):
		var p = place[0]+part*line.thickness*scale*place[1]
		return Vector3(p.x, terrain.ground_at(place[0])-0.05*scale, p.y))

static func _add_quad(shapes, corners: Array, normal: Vector3, along: Vector2, across: Vector2):
	var uvs = [ Vector2(along.x, across.x), Vector2(along.y, across.x), Vector2(along.y, across.y), Vector2(along.x, across.y) ]
	var order = [ 0, 1, 2, 0, 2, 3 ]
	if (corners[1]-corners[0]).cross(corners[2]-corners[0]).dot(normal) > 0:
		order = [ 0, 2, 1, 0, 3, 2 ]
	for i in order:
		shapes.vertices.append(corners[i])
		shapes.normals.append(normal)
		shapes.colors.append(shapes.color)
		shapes.uvs.append(uvs[i])
		shapes.uv2s.append(shapes.uv2)

# Returns triangles that stop cars and people, and low ones are a little higher than they look
static func collision_faces(barriers: Dictionary, terrain, scale: float) -> PackedVector3Array:
	var shapes = Shapes.new()
	for line in barriers.lines:
		var solid = { thickness = max(line.thickness, SOLID_THICKNESS), points = line.points }
		var places = _follow(solid, scale)
		var up = Vector3(0, max(line.height, SOLID_HEIGHT)*scale, 0)
		solid.height = line.height
		for i in range(places.size()-1):
			_add_part(shapes, solid, places[i], places[i+1], terrain, up, scale)
	for post in barriers.posts:
		shapes.frame = Transform3D(Basis().scaled(scale*Vector3.ONE), Vector3(post.position.x, terrain.ground_at(post.position), post.position.y))
		shapes.add_box(Vector3(0, 0.45, 0), Vector3(0.24, 1.0, 0.24) if post.kind == "bollard" else Vector3(1.0, 0.8, 0.6))
	return shapes.vertices
