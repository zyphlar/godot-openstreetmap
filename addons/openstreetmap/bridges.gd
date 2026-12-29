extends MeshInstance3D

# Draws the decks, walls, railings and piers below raised roads, and the walls and roofs of tunnels and streets below the ground. Also builds their collision faces

const Terrain = preload("res://addons/openstreetmap/terrain.gd")
const Network = preload("res://addons/openstreetmap/road_network.gd")
const Passages = preload("res://addons/openstreetmap/passages.gd")
const Cuttings = preload("res://addons/openstreetmap/cuttings.gd")
const Shores = preload("res://addons/openstreetmap/shores.gd")
const Structures = preload("res://addons/openstreetmap/bridge_structures.gd")
const Garages = preload("res://addons/openstreetmap/garages.gd")

@export var material : Material

# The zero alpha tells the road shader to draw plain concrete
const DECK_COLOR = Color(0.58, 0.57, 0.54, 0.0)
const RAILING_COLOR = Color(0.7, 0.69, 0.66, 0.0)

# In the order of the kinds in bridge_structures.gd
const BEAM_COLORS = [ Color(0.36, 0.42, 0.42, 0.0), Color(0.3, 0.31, 0.32, 0.0), DECK_COLOR ]

# These are in meters
const RAILING_HEIGHT = 0.95
const RAILING_WIDTH = 0.22
# Lower edges stay open so that people can step off
const OPEN_HEIGHT = 0.5
const CEILING_COLOR = Color(0.46, 0.45, 0.43, 0.0)
# Keeps the top of the deck below the road surface
const SINK = 0.02
# Walls and sides reach this far into the ground
const FOOT = 0.3
const EARTH_COLOR = Color(0.3, 0.27, 0.22, 0.0)

func update_data(data):
	show_built(build(data))

func show_built(built):
	mesh = built

# Tiles call this outside the main thread, so it only returns the mesh
func build(data) -> Mesh:
	var surface = SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var network = data.road_network
	var low_surface = SurfaceTool.new()
	low_surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for deck in all_decks(network):
		add_deck(low_surface if _is_low(deck) else surface, deck, network.scale)
	for pier in network.piers:
		add_pier(surface, pier, network.scale)
	for wall in network.cutting_walls:
		_add_cutting_wall(surface, wall, network.scale)
	add_passages(surface, network)
	for room in network.rooms:
		_add_room(surface, room, network.scale)
	var result = ArrayMesh.new()
	_finish(result, surface, data.terrain)
	_finish(result, low_surface, data.terrain, true)
	# Structures have true elevations already
	surface = SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for beam in network.beams:
		add_beam(surface, beam)
	for panel in network.panels:
		add_quad(surface, panel.points[0], panel.points[1], panel.points[2], panel.points[3], DECK_COLOR, panel.normal)
	for garage in network.garages:
		for shape in Garages.shapes(garage, network.scale):
			var p = shape.points
			if p.size() == 3:
				_add_triangle(surface, p[0], p[1], p[2], shape.color, shape.normal)
			else:
				add_quad(surface, p[0], p[1], p[2], p[3], shape.color, shape.normal)
	_finish(result, surface, null)
	return result

# Low ramps bend with the ground like the road on them, and junctions stay straight like theirs
static func _is_low(deck) -> bool:
	return !deck.get("is_bridge", false) and !deck.get("is_junction", false) and Array(deck.heights).all(func(height): return abs(height) < Network.LOW)

func _finish(result: ArrayMesh, surface: SurfaceTool, terrain, bends = false):
	var arrays = surface.commit_to_arrays()
	if arrays[Mesh.ARRAY_VERTEX] == null or arrays[Mesh.ARRAY_VERTEX].is_empty():
		return
	if bends:
		arrays = terrain.drape(arrays)
	elif terrain != null:
		arrays[Mesh.ARRAY_VERTEX] = Terrain.raise(arrays[Mesh.ARRAY_VERTEX], terrain.grid, terrain.size)
	result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	result.surface_set_material(result.get_surface_count()-1, material)

# Junctions become rings around their center that match the road surface, and a strip along every corner that carries the wall
static func all_decks(network) -> Array:
	var decks = network.decks.duplicate()
	for junction in network.junctions:
		if !junction.is_raised:
			continue
		var count = junction.outline.size()
		var rings = junction.heights.size()-1
		# The outline has the left end of a road and then the corner to the next road, for every road
		var mouths = { }
		var start = 0
		for side in junction.sides:
			mouths[start] = true
			for i in range(side.points.size()-1):
				var points = PackedVector2Array()
				var heights = PackedFloat32Array()
				for k in [ i, i+1 ]:
					points.append_array([ junction.outline[start+1+k], side.points[k] ])
					heights.append_array([ junction.heights[-1][start+1+k], side.heights[-1][k] ])
				decks.append(_junction_deck(junction, points, heights, side.walls[i], [ junction.is_grounded and i == 0, junction.is_grounded and i == side.points.size()-2 ]))
				decks[-1].is_strip = true
			start += side.points.size()+1
		for i in range(count):
			var next = (i+1)%count
			for ring in range(rings):
				var points = PackedVector2Array()
				var heights = PackedFloat32Array()
				for k in [ i, next ]:
					for edge in [ ring, ring+1 ]:
						points.append(junction.center.lerp(junction.outline[k], float(edge)/rings))
						heights.append(junction.heights[edge][k])
				decks.append(_junction_deck(junction, points, heights, false, [ false, false ], mouths.has(i) and ring == rings-1 and junction.is_grounded))
	return decks

static func _junction_deck(junction, points: PackedVector2Array, heights: PackedFloat32Array, has_wall: bool, ends: Array, is_mouth = false) -> Dictionary:
	return { points = points, heights = heights, walls = [ false, has_wall ], is_grounded = junction.is_grounded, is_bridge = junction.is_bridge, is_flush = junction.get("is_flush", false), ends = ends, mouth = is_mouth, is_covered = junction.is_covered, is_junction = true }

# Decks are sorted into squares of this many tile units
const CELL = 20.0

# Lists the decks that touch every square, which makes it quick to find those at a position
static func deck_grid(network) -> Dictionary:
	var grid = { }
	for deck in all_decks(network):
		var area = Rect2(deck.points[0], Vector2.ZERO)
		for point in deck.points:
			area = area.expand(point)
		for x in range(floori(area.position.x/CELL), floori(area.end.x/CELL)+1):
			for y in range(floori(area.position.y/CELL), floori(area.end.y/CELL)+1):
				var cell = Vector2i(x, y)
				if !grid.has(cell):
					grid[cell] = [ ]
				grid[cell].append(deck)
	return grid

# Returns the corners of a deck in the order start left, start right, end left and end right
static func corners(deck, offset: float) -> Array:
	var result = [ ]
	for i in range(4):
		result.append(Vector3(deck.points[i].x, deck.heights[i]+offset, deck.points[i].y))
	return result

static func add_quad(surface, a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color, normal: Vector3):
	var is_flipped = (b-a).cross(c-a).dot(normal) > 0
	surface.set_color(color)
	surface.set_normal(normal)
	for p in [ a, c, b, a, d, c ] if is_flipped else [ a, b, c, a, c, d ]:
		surface.add_vertex(p)

# Returns both ends of a wall, which moves inward where another deck passes too closely
static func wall_corners(deck, top, side: int) -> Array:
	return [ 0, 2 ].map(func(end):
		var across = top[end+1-side]-top[end+side]
		return top[end+side]+across.normalized()*deck.insets[end+side] if deck.has("insets") else top[end+side])

# Returns how far down a wall reaches from a deck
static func wall_bottom(height: float, deck, scale: float) -> float:
	return 0.0 if deck.is_grounded else max(0.0, height-Network.DECK_THICKNESS*scale)

static func add_deck(surface, deck, scale: float):
	var top = corners(deck, -SINK*scale)
	if deck.get("is_flush", false):
		for side in range(2):
			if deck.walls[side]:
				var out = Vector3(top[side+2].z-top[side].z, 0, top[side].x-top[side+2].x).normalized()
				add_quad(surface, top[side], top[side+2], _at(top[side+2], -FOOT*scale), _at(top[side], -FOOT*scale), EARTH_COLOR, out if side == 0 else -out)
		return
	add_quad(surface, top[0], top[1], top[3], top[2], DECK_COLOR, Vector3.UP)
	_close_sides(surface, deck, top, scale)
	if Cuttings.is_cut(deck.heights):
		if deck.get("is_covered", false):
			var ceiling = top.map(func(corner): return _at(corner, min(-Cuttings.SLAB*scale, corner.y+(Cuttings.ROOM+SINK)*scale if deck.get("is_below_hill", false) else INF)))
			add_quad(surface, ceiling[0], ceiling[1], ceiling[3], ceiling[2], CEILING_COLOR, Vector3.DOWN)
		return
	if !deck.is_grounded:
		var below = corners(deck, -Network.DECK_THICKNESS*scale)
		add_quad(surface, below[0], below[1], below[3], below[2], DECK_COLOR, Vector3.DOWN)
	# Closes the space inside the deck, also where another road runs beside it or a bridge begins
	for edge in [ [ 0, 1, deck.ends[0] ], [ 2, 3, deck.ends[1] ], [ 0, 2, !deck.has("mouth") and !deck.walls[0] ], [ 1, 3, deck.get("mouth", !deck.has("mouth") and !deck.walls[1]) ] ]:
		if edge[2] and max(top[edge[0]].y, top[edge[1]].y) > OPEN_HEIGHT*scale:
			add_curtain(surface, top[edge[0]], top[edge[1]], 0.25*(top[0]+top[1]+top[2]+top[3]), deck, scale)
	for side in range(2):
		if !deck.walls[side]:
			continue
		var wall = wall_corners(deck, top, side)
		var from = wall[0]
		var to = wall[1]
		var outside = Vector3(to.z-from.z, 0, from.x-to.x).normalized()
		if outside.dot(top[side]-top[1-side]) < 0:
			outside = -outside
		var low = min(deck.heights[side], deck.heights[side+2])
		var foot = wall_bottom(low, deck, scale)
		var from_foot = Vector3(from.x, wall_bottom(deck.heights[side], deck, scale) if foot > 0 else 0.0, from.z)
		var to_foot = Vector3(to.x, wall_bottom(deck.heights[side+2], deck, scale) if foot > 0 else 0.0, to.z)
		if deck.is_grounded:
			from_foot.y -= FOOT*scale
			to_foot.y -= FOOT*scale
		add_quad(surface, from, to, to_foot, from_foot, DECK_COLOR, outside)
		if low > OPEN_HEIGHT*scale:
			var up = Vector3(0, (RAILING_HEIGHT+SINK)*scale, 0)
			var inside = -RAILING_WIDTH*scale*outside
			add_quad(surface, from, to, to+up, from+up, RAILING_COLOR, outside)
			add_quad(surface, from+inside, to+inside, to+inside+up, from+inside+up, RAILING_COLOR, -outside)
			add_quad(surface, from+up, to+up, to+inside+up, from+inside+up, RAILING_COLOR, Vector3.UP)

# Edges a little above the ground would show the opening below the street
static func _close_sides(surface, deck, top: Array, scale: float):
	if !deck.is_grounded or deck.get("is_covered", false):
		return
	for side in [ 1 ] if deck.has("is_strip") else [ ] if deck.has("is_junction") else [ 0, 1 ]:
		var from = top[side]
		var to = top[side+2]
		if deck.walls[side] or max(from.y, to.y) <= 0:
			continue
		var outside = Vector3(to.z-from.z, 0, from.x-to.x).normalized()
		if outside.dot(top[side]-top[1-side]) < 0:
			outside = -outside
		add_quad(surface, from, to, _at(to, min(to.y, 0.0)-FOOT*scale), _at(from, min(from.y, 0.0)-FOOT*scale), DECK_COLOR, outside)

# Streets below the ground stand between walls, with a parapet along the edge of the ground
static func _add_cutting_wall(surface, wall, scale: float):
	var from = Vector3(wall.from.x, 0, wall.from.y)
	var to = Vector3(wall.to.x, 0, wall.to.y)
	var side = Vector3(wall.side.x, 0, wall.side.y)
	add_quad(surface, _at(from, wall.bottoms[0]-SINK*scale), _at(to, wall.bottoms[1]-SINK*scale), _at(to, wall.tops[1]), _at(from, wall.tops[0]), DECK_COLOR, side)
	if _has_parapet(wall, scale):
		_add_parapet(surface, from, to, side, scale)

# Walls that end above the ground lie across a street where it comes up
static func _has_parapet(wall, scale: float) -> bool:
	return max(wall.bottoms[0], wall.bottoms[1]) < 0 and max(wall.tops[0], wall.tops[1]) > -0.001 and min(wall.bottoms[0], wall.bottoms[1]) < (-0.9*Cuttings.SLAB if wall.is_partial else -OPEN_HEIGHT)*scale

static func _at(p: Vector3, height: float) -> Vector3:
	return Vector3(p.x, height, p.z)

static func _add_parapet(surface, from: Vector3, to: Vector3, inside: Vector3, scale: float):
	var up = Vector3(0, RAILING_HEIGHT*scale, 0)
	var back = -RAILING_WIDTH*scale*inside
	add_quad(surface, from, to, to+up, from+up, RAILING_COLOR, inside)
	add_quad(surface, from+back, to+back, to+back+up, from+back+up, RAILING_COLOR, -inside)
	add_quad(surface, from+up, to+up, to+back+up, from+back+up, RAILING_COLOR, Vector3.UP)

static func add_curtain(surface, from: Vector3, to: Vector3, middle: Vector3, deck, scale: float):
	var outside = Vector3(to.z-from.z, 0, from.x-to.x).normalized()
	if outside.dot(0.5*(from+to)-middle) < 0:
		outside = -outside
	add_quad(surface, from, to, Vector3(to.x, wall_bottom(to.y+SINK*scale, deck, scale), to.z), Vector3(from.x, wall_bottom(from.y+SINK*scale, deck, scale), from.z), DECK_COLOR, outside)

static func add_pier(surface, pier, scale: float):
	# Piers reach down to the water, which lies lower than the ground
	var foot = Vector3(0, -Shores.DEPTH*scale, 0)
	var along = 0.5*Network.PIER_SIZE*scale*Vector3(pier.direction.x, 0, pier.direction.y)
	var across = 0.5*pier.width*Vector3(-pier.direction.y, 0, pier.direction.x)
	var center = Vector3(pier.position.x, 0, pier.position.y)
	var up = Vector3(0, pier.height, 0)
	for axes in [ [ along, across ], [ across, along ] ]:
		for side in [ -1, 1 ]:
			var a = center+side*axes[0]-axes[1]
			var b = center+side*axes[0]+axes[1]
			add_quad(surface, a+foot, b+foot, b+up, a+up, DECK_COLOR, side*axes[0].normalized())

static func add_beam(surface, beam):
	var color = BEAM_COLORS[beam.kind]
	if beam.color != "":
		color = Color(Color.from_string(beam.color, color), 0.0)
	var axes = beam_axes(beam)
	for i in range(4):
		var out = axes[i%2]*(1 if i < 2 else -1)
		var side = axes[1-i%2]
		add_quad(surface, beam.from+out-side, beam.from+out+side, beam.to+out+side, beam.to+out-side, color, out.normalized())

# Returns half of the width and height of a beam
static func beam_axes(beam) -> Array:
	var along = (beam.to-beam.from).normalized()
	var side = beam.side if abs(along.dot(beam.side)) < 0.7 else Vector3.UP
	var up = along.cross(side).normalized()
	return [ 0.5*beam.size*up.cross(along), 0.5*beam.size*up ]

# Tunnels have thick walls and a roof, and passages inside a building only show their inner side
static func add_passages(surface, network):
	var scale = network.scale
	var roof = Vector3(0, Passages.ROOF*scale, 0)
	for wall in network.passage_walls:
		var from = Vector3(wall.from.x, wall.floors[0] if wall.has("floors") else 0.0, wall.from.y)
		var to = Vector3(wall.to.x, wall.floors[1] if wall.has("floors") else 0.0, wall.to.y)
		var inward = Vector3(wall.inward.x, 0, wall.inward.y)
		var normal = Vector3(to.z-from.z, 0, from.x-to.x).normalized()
		if normal.dot(inward) < 0:
			normal = -normal
		var top = Vector3(0, wall.top, 0)
		add_quad(surface, from, to, to+top, from+top, RAILING_COLOR, normal)
		if wall.is_tunnel:
			var outside = -Passages.THICKNESS*scale*normal
			var along = (to-from).normalized()
			add_quad(surface, from+outside, to+outside, to+outside+roof, from+outside+roof, DECK_COLOR, -normal)
			add_quad(surface, from, from+outside, from+outside+roof, from+roof, DECK_COLOR, -along)
			add_quad(surface, to, to+outside, to+outside+roof, to+roof, DECK_COLOR, along)
			add_quad(surface, from+roof, to+roof, to+outside+roof, from+outside+roof, DECK_COLOR, Vector3.UP)
	for ceiling in network.passage_ceilings:
		var points = range(ceiling.points.size()).map(func(i): return Vector3(ceiling.points[i].x, ceiling.height+(ceiling.floors[i] if ceiling.has("floors") else 0.0), ceiling.points[i].y))
		var indices = Geometry2D.triangulate_polygon(ceiling.points)
		for i in range(0, indices.size(), 3):
			_add_triangle(surface, points[indices[i]], points[indices[i+1]], points[indices[i+2]], CEILING_COLOR, Vector3.DOWN)
			if ceiling.is_tunnel:
				var up = Vector3(0, roof.y-ceiling.height, 0)
				_add_triangle(surface, points[indices[i]]+up, points[indices[i+1]]+up, points[indices[i+2]]+up, DECK_COLOR, Vector3.UP)
		if ceiling.is_tunnel and points.size() == 4:
			# Shows at both ends of a tunnel
			for end in [ [ 0, 1, 2 ], [ 3, 2, 1 ] ]:
				var up = Vector3(0, roof.y-ceiling.height, 0)
				var ahead = points[end[0]]-points[end[2]]
				add_quad(surface, points[end[0]], points[end[1]], points[end[1]]+up, points[end[0]]+up, DECK_COLOR, ahead.normalized())

# Draws the floor, ceiling and parking spaces of an underground garage, and cuttings.gd adds its walls
static func _add_room(surface, room, scale: float):
	for shape in room.floors:
		var points = range(3).map(func(i): return Vector3(shape.points[i].x, shape.heights[i], shape.points[i].y))
		_add_triangle(surface, points[0], points[1], points[2], Garages.FLOOR_COLOR, Vector3.UP)
		points = points.map(func(p): return _at(p, Garages.room_ceiling(p.y, scale)))
		_add_triangle(surface, points[0], points[1], points[2], CEILING_COLOR, Vector3.DOWN)
	for line in room.lines:
		var side = 0.5*Garages.LINE_WIDTH*scale*(line[1]-line[0]).normalized().orthogonal()
		var corners = [ [ line[0]-side, line[2] ], [ line[0]+side, line[2] ], [ line[1]+side, line[3] ], [ line[1]-side, line[3] ] ].map(func(corner): return Vector3(corner[0].x, corner[1]+0.03*scale, corner[0].y))
		add_quad(surface, corners[0], corners[1], corners[2], corners[3], Garages.LINE_COLOR, Vector3.UP)

static func _add_triangle(surface, a: Vector3, b: Vector3, c: Vector3, color: Color, normal: Vector3):
	surface.set_color(color)
	surface.set_normal(normal)
	for p in [ a, c, b ] if (b-a).cross(c-a).dot(normal) > 0 else [ a, b, c ]:
		surface.add_vertex(p)

# Returns triangles that vehicles and people drive on and bump into
static func collision_faces(network, terrain) -> PackedVector3Array:
	var faces = PackedVector3Array()
	var low_faces = PackedVector3Array()
	var scale = network.scale
	for deck in all_decks(network):
		var top = corners(deck, 0.0)
		_add_faces(low_faces if _is_low(deck) else faces, [ top[0], top[1], top[3], top[2] ])
		if Cuttings.is_cut(deck.heights):
			continue
		for i in range(2):
			# Stays below the deck, and wheels never touch it
			var edge = [ top[2*i]-Vector3(0, 0.5*scale, 0), top[2*i+1]-Vector3(0, 0.5*scale, 0) ]
			if deck.ends[i] and deck.is_grounded and min(edge[0].y, edge[1].y) > scale:
				_add_faces(faces, [ Vector3(edge[0].x, 0, edge[0].z), Vector3(edge[1].x, 0, edge[1].z), edge[1], edge[0] ])
		for side in range(2):
			var low = min(deck.heights[side], deck.heights[side+2])
			if deck.walls[side] and low > OPEN_HEIGHT*scale:
				var foot = Vector3(0, -0.5*scale if wall_bottom(low, deck, scale) > 0 else -INF, 0)
				var up = Vector3(0, RAILING_HEIGHT*scale, 0)
				var wall = wall_corners(deck, top, side)
				var a = wall[0]
				var b = wall[1]
				var a_foot = Vector3(a.x, max(0.0, a.y+foot.y), a.z)
				var b_foot = Vector3(b.x, max(0.0, b.y+foot.y), b.z)
				_add_faces(faces, [ a_foot, b_foot, b+up, a+up ])
	for pier in network.piers:
		var across = 0.5*pier.width*Vector3(-pier.direction.y, 0, pier.direction.x)
		var center = Vector3(pier.position.x, 0, pier.position.y)
		var up = Vector3(0, pier.height, 0)
		_add_faces(faces, [ center-across, center+across, center+across+up, center-across+up ])
	for wall in network.cutting_walls:
		var from = Vector3(wall.from.x, 0, wall.from.y)
		var to = Vector3(wall.to.x, 0, wall.to.y)
		var up = RAILING_HEIGHT*scale if _has_parapet(wall, scale) else 0.0
		_add_faces(faces, [ _at(from, wall.bottoms[0]), _at(to, wall.bottoms[1]), _at(to, wall.tops[1]+up), _at(from, wall.tops[0]+up) ])
	for wall in network.passage_walls:
		var from = Vector3(wall.from.x, wall.floors[0] if wall.has("floors") else 0.0, wall.from.y)
		var to = Vector3(wall.to.x, wall.floors[1] if wall.has("floors") else 0.0, wall.to.y)
		var top = Vector3(0, wall.top, 0)
		_add_faces(faces, [ from, to, to+top, from+top ])
	for room in network.rooms:
		for shape in room.floors:
			_add_triangle_faces(faces, range(3).map(func(i): return Vector3(shape.points[i].x, shape.heights[i], shape.points[i].y)))
	faces = Terrain.raise(faces, terrain.grid, terrain.size)
	faces.append_array(terrain.drape_faces(low_faces))
	for beam in network.beams:
		if beam.is_solid:
			for axis in beam_axes(beam):
				_add_faces(faces, [ beam.from-axis, beam.from+axis, beam.to+axis, beam.to-axis ])
	for garage in network.garages:
		for shape in Garages.shapes(garage, scale, true):
			if shape.is_solid and shape.points.size() == 3:
				_add_triangle_faces(faces, shape.points)
			elif shape.is_solid:
				_add_faces(faces, shape.points)
	return faces

static func _add_triangle_faces(faces, points: Array):
	for i in [ 0, 1, 2, 0, 2, 1 ]:
		faces.append(points[i])

# Both directions are solid
static func _add_faces(faces, quad):
	for i in [ 0, 1, 2, 0, 2, 3, 0, 2, 1, 0, 3, 2 ]:
		faces.append(quad[i])
