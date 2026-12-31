extends MeshInstance3D

# Finds the mapped platforms of railways in a tile and draws them with their name signs. Slopes from skirts.gd lead from low ones to the ground. The boards show when the next train of trains.gd arrives

const Shapes = preload("res://addons/openstreetmap/shapes.gd")
const Network = preload("res://addons/openstreetmap/road_network.gd")
const Barriers = preload("res://addons/openstreetmap/barriers.gd")
const Geometry = preload("res://addons/openstreetmap/global/geometry.gd")
const Steps = preload("res://addons/openstreetmap/steps.gd")
const Text = preload("res://addons/openstreetmap/letters.gd")
const SignNames = preload("res://addons/openstreetmap/sign_names.gd")
const Skirts = preload("res://addons/openstreetmap/skirts.gd")
const Terrain = preload("res://addons/openstreetmap/terrain.gd")

@export var material : Material
@export var name_material : Material
@export var time_material : Material

# These are in meters. People step onto platforms of this height without a jump
const HEIGHT = 0.28
# Names with one of these only tell which platform of the station it is
const PLATFORM_WORDS = [ "platform", "track", "gleis", "bahnsteig", "voie", "quai", "番線", "ホーム" ]
# Platforms on the ground take the level of their station unless their track differs by more than this
const LEVEL_REACH = 0.6
const LINE_WIDTH = 3.0
# Platforms without a track that is closer than this are underground or belong to one that isn't there
const TRACK_REACH = 12.0
# Trains need this much space beside the middle of their track
const TRACK_SPACE = 1.65
# Slopes beside platforms stay farther away from it
const SLOPE_SPACE = 1.9
const STEP = 6.0
# Stairs this far below a platform still need an opening in it
const HEADROOM = 2.3
# People are wider than the points that they walk along
const SHOULDERS = 0.5
const THICKNESS = 0.6
const EDGE_REACH = 3.2
const EDGE_WIDTH = 0.35
const MIN_AREA = 5.0
# Name plates along a platform are this far apart, and stops without a platform this close don't get a sign of their own
const PLATE_DISTANCE = 26.0
const STOP_REACH = 45.0
# Platforms without a name use the one of the closest stop within this distance
const NAME_REACH = 160.0
const BOARD_SIZE = Vector2(2.4, 1.2)
const BOARD_HEIGHT = 2.85
const PLATE_SIZE = Vector2(2.2, 0.4)
const PLATE_HEIGHT = 1.75
const ROW = 0.36
const LETTER_SCALE = 0.55

const CONCRETE = Color(0.66, 0.65, 0.62)
const WARNING_YELLOW = Color(0.88, 0.68, 0.12)
const STEEL = Color(0.33, 0.35, 0.37)
const PANEL = Color(0.05, 0.08, 0.16)

# Only tiles this close to the center show their platforms, in units, and boards change this often in seconds
const REACH = 420.0
const REFRESH_SECONDS = 0.5
const SCHEDULED = "scheduled_trains"
const IDLE_TEXT = "Trains every few minutes"

var is_near = true
var boards = [ ]
var shown_texts = [ ]
var tile_scale = 1.0
var wait = 0.0

# Returns the platforms as polygons with the height of each corner above the ground, and the signs with the angle of their track. The network needs its finished tracks, and stops come from railways.gd
static func find(network: Dictionary, map: Dictionary, nodes: Dictionary, stops: Array, rect: Rect2, scale: float, buildings: Array, terrain) -> Dictionary:
	var result = { slabs = [ ], signs = [ ] }
	var rails = _find_rails(network, terrain)
	var cell = 12.0*scale
	var grid = null
	var corners = PackedVector2Array([ rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y) ])
	for id in map.ways if !rails.is_empty() else { }:
		var way = map.ways[id]
		if !is_platform(way.tags) or way.refs.size() < 2:
			continue
		var points = Network._points(way.refs, nodes)
		if points.size() < 2 or !rect.intersects(Network._box(points).grow(0.01)):
			continue
		var is_ring = way.refs[0] == way.refs[-1] and way.refs.size() > 3
		var outlines = [ points.slice(1) ] if is_ring else Geometry2D.offset_polyline(points, 0.5*LINE_WIDTH*scale, Geometry2D.JOIN_MITER, Geometry2D.END_BUTT)
		if outlines.is_empty() or (int(way.tags.get("layer", "0")) == 0 and int(way.tags.get("level", "0")) == 0) and buildings.any(func(building): return building.bottom < 2.0*scale and !building.get("is_open", false) and Geometry2D.is_point_in_polygon(Network._box(points).get_center(), building.points)):
			continue
		var reach = Network._box(points).grow(2.0*TRACK_REACH*scale)
		var near = rails.filter(func(rail): return reach.intersects(rail.box))
		# Bridges may pass above a platform, and raised platforms are above other tracks
		var is_raised = int(way.tags.get("layer", "0")) > 0 or int(way.tags.get("level", "0")) > 0 or way.tags.get("bridge", "no") != "no"
		for height in [ is_raised, !is_raised ]:
			var level = near.filter(func(rail): return rail.is_raised == height)
			if Array(points).any(func(p): return _closest_rail(p, level, TRACK_REACH*scale) != null):
				near = level
				break
		if !Array(points).any(func(p): return _closest_rail(p, near, TRACK_REACH*scale) != null):
			continue
		if grid == null:
			grid = Network._segment_grid(network.pieces, cell)
		for part in _cut_free(outlines, near, network, scale, terrain):
			_add_signs(result.signs, part, way.tags, stops, near, rect, scale, terrain, buildings)
			for piece in Geometry2D.intersect_polygons(part, corners):
				if !Geometry2D.is_polygon_clockwise(piece) and abs(Geometry.polygon_area(piece)) > scale*scale:
					var ring = _make_ring(piece, scale)
					if ring.is_empty():
						continue
					var slab = { number = number_of(way.tags), points = ring, lifts = PackedFloat32Array(Array(ring).map(func(p): return _lift_at(p, near, scale, terrain))), edges = _find_edges(ring, near, scale) }
					slab.skirt = _make_skirt(slab, near, network, grid, cell, rect, scale, terrain)
					result.slabs.append(slab)
	for stop in stops:
		if !stop.is_on_track or !rect.has_point(stop.position) or result.signs.any(func(other): return other.position.distance_to(stop.position) < STOP_REACH*scale):
			continue
		if grid == null:
			grid = Network._segment_grid(network.pieces, cell)
		var rail = _closest_rail(stop.position, rails, 0.5*TRACK_REACH*scale)
		if rail == null or rail.is_raised:
			continue
		# Stands beside the street when the track runs on one
		var along = (rail.to-rail.from).normalized()
		for step in range(18):
			var place = stop.position+(1 if step%2 == 0 else -1)*(2.6+0.5*step)*scale*along.orthogonal()
			if !Barriers._is_on_lanes(place, grid, cell, network, scale) and _closest_rail(place, rails, 2.4*scale) == null and !buildings.any(func(building): return building.bottom < 4.0*scale and Geometry2D.is_point_in_polygon(place, building.points)):
				result.signs.append({ position = place, angle = along.angle(), name = stop.name, lift = _lift_at(place, rails, scale, terrain)-HEIGHT*scale, is_board = true })
				break
	return result

# Returns the slope from a platform to the ground, which leaves out tracks, streets and the border of the tile
static func _make_skirt(slab: Dictionary, rails: Array, network: Dictionary, grid: Dictionary, cell: float, rect: Rect2, scale: float, terrain) -> PackedVector3Array:
	var count = slab.points.size()
	var tops = PackedFloat32Array(range(count).map(func(i): return Skirts.ground_at(terrain, slab.points[i])+slab.lifts[i]))
	var closed = Array(slab.edges)
	for i in range(count):
		for axis in range(2):
			for border in [ rect.position[axis], rect.end[axis] ]:
				if max(abs(slab.points[i][axis]-border), abs(slab.points[(i+1)%count][axis]-border)) < 0.01:
					closed.append(i)
	return Skirts.build(slab.points, tops, terrain, scale, func(p): return _closest_rail(p, rails, SLOPE_SPACE*scale) == null and !Barriers._is_on_lanes(p, grid, cell, network, scale), closed)

# Opens the parapets of viaducts beside raised platforms
static func open_walls(decks: Array, slabs: Array, scale: float, terrain = null):
	for slab in slabs:
		if Array(slab.lifts).max() < 2.0*scale:
			continue
		var box = Network._box(slab.points).grow(2.0*scale)
		for deck in decks:
			for side in [ 0, 1 ] if box.has_point(deck.points[0]) or box.has_point(deck.points[3]) else [ ]:
				var middle = 0.5*(deck.points[side]+deck.points[side+2])
				if deck.walls[side] and abs(_height_above_sea(middle, 0.5*(deck.heights[side]+deck.heights[side+2]), terrain)-_slab_height(slab, middle, terrain)) < 2.5*scale and (Geometry2D.is_point_in_polygon(middle, slab.points) or range(slab.points.size()).any(func(i): return Geometry2D.get_closest_point_to_segment(middle, slab.points[i-1], slab.points[i]).distance_to(middle) < 1.2*scale)):
					deck.walls[side] = false

static func _height_above_sea(p: Vector2, height: float, terrain) -> float:
	return height+(terrain.ground_at(p) if terrain != null else 0.0)

static func _slab_height(slab: Dictionary, p: Vector2, terrain) -> float:
	var nearest = range(slab.points.size()).reduce(func(a, b): return b if slab.points[b].distance_squared_to(p) < slab.points[a].distance_squared_to(p) else a)
	return _height_above_sea(slab.points[nearest], slab.lifts[nearest], terrain)

# Bus platforms and those below the ground stay out
static func is_platform(tags: Dictionary) -> bool:
	if tags.get("railway", "") != "platform" and !(tags.get("public_transport", "") == "platform" and [ "train", "tram", "light_rail", "subway", "monorail" ].any(func(key): return tags.get(key, "") == "yes")):
		return false
	return !tags.has("building") and int(tags.get("layer", "0")) >= 0 and int(tags.get("level", "0")) >= 0 and tags.get("tunnel", "no") == "no" and tags.get("location", "") != "underground"

# Lists the segments of all tracks with their heights above the ground, and heights of tracks on bridges also count the ground below
# Trams have long numbers for their stops that don't tell the track, and some tracks have the name of their line
static func number_of(tags: Dictionary) -> String:
	var number = tags.get("railway:track_ref", tags.get("local_ref", tags.get("ref", "")))
	return number if number.length() < 4 else ""

static func _find_rails(network: Dictionary, terrain) -> Array:
	var result = [ ]
	for track in network.tracks:
		for i in range(track.positions.size()-1):
			var ends = [ i, i+1 ].map(func(j): return Network.height_above_sea(track, j, terrain))
			result.append({ from = track.positions[i], to = track.positions[i+1], tops = ends, box = Rect2(track.positions[i], Vector2.ZERO).expand(track.positions[i+1]).grow(0.01), is_raised = max(abs(track.heights[i]), abs(track.heights[i+1])) > 0.5*network.scale })
	return result

static func _closest_rail(p: Vector2, rails: Array, reach: float):
	var best = null
	for rail in rails:
		var distance = Geometry2D.get_closest_point_to_segment(p, rail.from, rail.to).distance_to(p)
		if distance < reach:
			reach = distance
			best = rail
	return best

static func _lift_at(p: Vector2, rails: Array, scale: float, terrain) -> float:
	var rail = _closest_rail(p, rails, 2.0*TRACK_REACH*scale)
	if rail == null:
		return HEIGHT*scale
	var share = clamp((p-rail.from).dot(rail.to-rail.from)/max((rail.to-rail.from).length_squared(), 0.0001), 0.0, 1.0)
	var top = lerp(rail.tops[0], rail.tops[1], share)
	if !rail.is_raised and terrain != null and terrain.level != null:
		var station = terrain.level.find_station(p, 0)
		if station[1] > 0.0 and abs(station[0]*scale-top) < LEVEL_REACH*scale:
			top = station[0]*scale
	var lift = top+HEIGHT*scale-(terrain.ground_at(p) if terrain != null else 0.0)
	# The ground stays below platforms that lie on it
	return lift if rail.is_raised else max(lift, 0.3*HEIGHT*scale)

# Takes the space of tracks and lanes out of platforms
static func _cut_free(outlines: Array, rails: Array, network: Dictionary, scale: float, terrain) -> Array:
	var parts = outlines.map(func(outline): return _wind(outline))
	var cutters = [ ]
	for rail in rails:
		if rail.from.distance_to(rail.to) > 0.01:
			cutters.append_array(Geometry2D.offset_polyline(PackedVector2Array([ rail.from, rail.to ]), TRACK_SPACE*scale, Geometry2D.JOIN_SQUARE, Geometry2D.END_BUTT))
	var box = parts.reduce(func(sum, part): return sum.merge(Network._box(part)), Network._box(parts[0]))
	for piece in network.pieces:
		if piece.level <= Network.PATH or !box.grow(20.0*scale).intersects(Network._box(piece.positions).grow(0.01)):
			continue
		for i in range(piece.positions.size()-1):
			var normals = [ piece.offsets[i], piece.offsets[i+1] ]
			if max(abs(piece.heights[i]), abs(piece.heights[i+1])) > 2.0*scale or !box.grow(20.0*scale).has_point(piece.positions[i]) or piece.positions[i].distance_to(piece.positions[i+1]) < 0.01:
				continue
			var lanes = [ piece.bounds[i][piece.roadway.x], piece.bounds[i][piece.roadway.y], piece.bounds[i+1][piece.roadway.y], piece.bounds[i+1][piece.roadway.x] ]
			cutters.append(_wind(PackedVector2Array([ piece.positions[i]+lanes[0]*normals[0], piece.positions[i]+lanes[1]*normals[0], piece.positions[i+1]+lanes[2]*normals[1], piece.positions[i+1]+lanes[3]*normals[1] ])))
	parts = _cut_stairs(parts, rails, network, scale, terrain)
	for cutter in cutters:
		var rest = [ ]
		if !box.intersects(Network._box(cutter)):
			continue
		for part in parts:
			var cut = Geometry2D.clip_polygons(part, cutter)
			# Openings in the middle would need their own walls, and those platforms stay whole
			rest.append_array(cut if !cut.any(func(polygon): return Geometry2D.is_polygon_clockwise(polygon)) else [ part ])
		parts = rest
	return parts.filter(func(part): return part.size() > 2 and abs(Geometry.polygon_area(part)) > MIN_AREA*scale*scale)

# Opens platforms above the stairs that lead to them. A cut through the middle of every opening keeps the parts without holes
static func _cut_stairs(parts: Array, rails: Array, network: Dictionary, scale: float, terrain) -> Array:
	var box = parts.reduce(func(sum, part): return sum.merge(Network._box(part)), Network._box(parts[0]))
	for piece in network.pieces:
		if piece.level != Network.PATH or !piece.is_raised or !box.intersects(Network._box(piece.positions)):
			continue
		for i in range(piece.positions.size()-1):
			var middle = 0.5*(piece.positions[i]+piece.positions[i+1])
			if !box.has_point(middle) or piece.positions[i].distance_to(piece.positions[i+1]) < 0.01:
				continue
			var drops = [ i, i+1 ].map(func(j): return _height_above_sea(piece.positions[j], _lift_at(piece.positions[j], rails, scale, terrain), terrain)-Network.height_above_sea(piece, j, terrain))
			if drops.max() < 0.35*scale or drops.min() > HEADROOM*scale:
				continue
			var sides = [ [ i, 0, -1 ], [ i, -1, 1 ], [ i+1, -1, 1 ], [ i+1, 0, -1 ] ].map(func(corner): return piece.positions[corner[0]]+(piece.bounds[corner[0]][corner[1]]+corner[2]*SHOULDERS*scale)*piece.offsets[corner[0]])
			var quad = _wind(PackedVector2Array(sides))
			var along = 1000.0*(piece.positions[i+1]-piece.positions[i]).normalized()
			var rest = [ ]
			for part in parts:
				var cut = Geometry2D.clip_polygons(part, quad)
				if cut.any(func(polygon): return Geometry2D.is_polygon_clockwise(polygon)):
					cut = [ ]
					for side in [ 1.0, -1.0 ]:
						var half = _wind(PackedVector2Array([ middle-along, middle+along, middle+along+side*along.orthogonal(), middle-along+side*along.orthogonal() ]))
						for polygon in Geometry2D.intersect_polygons(part, half):
							cut.append_array(Geometry2D.clip_polygons(polygon, quad))
				rest.append_array(cut.filter(func(polygon): return !Geometry2D.is_polygon_clockwise(polygon)))
			parts = rest
	return parts if !parts.is_empty() else [ ]

static func _wind(polygon: PackedVector2Array) -> PackedVector2Array:
	var result = polygon.duplicate()
	if Geometry2D.is_polygon_clockwise(result):
		result.reverse()
	return result

# Returns a ring with enough corners that triangles can fill, or an empty one when that's impossible
static func _make_ring(polygon: PackedVector2Array, scale: float) -> PackedVector2Array:
	for shape in [ polygon ]+Geometry2D.offset_polygon(polygon, -0.05*scale):
		var clean = PackedVector2Array()
		for p in shape:
			if clean.is_empty() or min(p.distance_to(clean[-1]), p.distance_to(clean[0])) > 0.1*scale:
				clean.append(p)
		for ring in [ _divide(clean, STEP*scale), clean ]:
			if ring.size() > 2 and !Geometry2D.triangulate_polygon(ring).is_empty():
				return ring
	return PackedVector2Array()

# Long sides follow the ground, which needs more corners
static func _divide(ring: PackedVector2Array, step: float) -> PackedVector2Array:
	var result = PackedVector2Array()
	for i in range(ring.size()):
		var to = ring[(i+1)%ring.size()]
		var count = max(1, ceili(ring[i].distance_to(to)/step))
		for j in range(count):
			result.append(ring[i].lerp(to, float(j)/count))
	return result

# Lists the sides that trains stop at, by the index of their first corner
static func _find_edges(ring: PackedVector2Array, rails: Array, scale: float) -> PackedInt32Array:
	var result = PackedInt32Array()
	for i in range(ring.size()):
		var to = ring[(i+1)%ring.size()]
		var rail = _closest_rail(0.5*(ring[i]+to), rails, EDGE_REACH*scale)
		if rail != null and abs((to-ring[i]).normalized().dot((rail.to-rail.from).normalized())) > 0.9:
			result.append(i)
	return result

# Puts a board near the middle of a platform, and name plates along the rest
static func _add_signs(signs: Array, outline: PackedVector2Array, tags: Dictionary, stops: Array, rails: Array, rect: Rect2, scale: float, terrain, buildings: Array):
	var center = Network._box(outline).get_center()
	var rail = _closest_rail(center, rails, INF)
	var along = (rail.to-rail.from).normalized()
	var across = along.orthogonal()
	var low = Array(outline).map(func(p): return p.dot(along)).min()
	var high = Array(outline).map(func(p): return p.dot(along)).max()
	var station = _name_of(tags, center, stops, scale)
	var houses = [ ]
	for building in buildings if !rail.is_raised else [ ]:
		if building.bottom < 4.0*scale and !building.get("is_open", false) and Network._box(building.points).intersects(Network._box(outline).grow(scale)):
			houses.append_array(Geometry2D.offset_polygon(building.points, 1.2*scale))
	var count = maxi(0, roundi((high-low)/(2.0*PLATE_DISTANCE*scale)))
	for i in range(-count, count+1):
		var at = 0.5*(low+high)+i*(high-low)/(2*count+1)
		var places = range(-20, 21).map(func(step): return at*along+(center.dot(across)+0.5*step*scale)*across).filter(func(p): return Geometry2D.is_point_in_polygon(p, outline) and !houses.any(func(house): return Geometry2D.is_point_in_polygon(p, house)))
		if places.is_empty() or !rect.has_point(places[places.size()/2]):
			continue
		var place = places[places.size()/2]
		signs.append({ position = place, angle = along.angle(), name = station, lift = _lift_at(place, rails, scale, terrain), is_board = i == 0 })

static func _name_of(tags: Dictionary, center: Vector2, stops: Array, scale: float) -> String:
	var best = tags.get("name", "")
	var nearest = NAME_REACH*scale
	var is_number = best.length() < 4 or PLATFORM_WORDS.any(func(word): return best.to_lower().contains(word))
	for stop in stops if is_number else [ ]:
		if stop.name != "" and stop.position.distance_to(center) < nearest:
			nearest = stop.position.distance_to(center)
			best = stop.name
	return best

func clear():
	mesh = null
	boards = [ ]
	shown_texts = [ ]
	if has_node("Times"):
		$Times.mesh = null

func update_data(data):
	show_built(build(data))

func show_built(built):
	clear()
	mesh = built.mesh
	boards = built.boards
	tile_scale = built.scale
	visible = is_near

func set_center(p: Vector2):
	is_near = p.distance_to(p.clamp(Vector2.ZERO, osm.TILE_SIZE*Vector2.ONE)) < REACH
	visible = is_near

# Tiles call this outside the main thread, so it only returns the mesh and the places of the boards
func build(data) -> Dictionary:
	var platforms = data.road_network.platforms
	var scale = data.road_network.scale
	var shapes = Shapes.new()
	shapes.uv = Vector2(0.0, 0.85)
	for slab in platforms.slabs:
		add_slab(shapes, slab, data.terrain, scale, true)
	add_ramps(shapes, data)
	Steps.add(shapes, data.road_network, data.terrain, data.terrain.size)
	var letters = Shapes.new()
	var found = [ ]
	for station_sign in platforms.signs:
		var p = station_sign.position
		var frame = Transform3D(Basis(Vector3.UP, -station_sign.angle).scaled(scale*Vector3.ONE), Vector3(p.x, data.terrain.ground_at(p)+station_sign.lift, p.y))
		shapes.frame = frame
		var station = SignNames.shorten(station_sign.name, 26, data.road_network.yellow_center)
		if station_sign.is_board:
			# Boards stand across the platform, and both sides show the same
			shapes.color = STEEL
			shapes.add_box(Vector3(0, 0.5*BOARD_HEIGHT, 0), Vector3(0.12, BOARD_HEIGHT+0.4, 0.12))
			shapes.color = PANEL
			shapes.add_box(Vector3(0, BOARD_HEIGHT, 0), Vector3(0.18, BOARD_SIZE.y, BOARD_SIZE.x))
			var faces = [ 1, -1 ].map(func(side): return frame*Transform3D(Basis(Vector3.UP, 0.5*PI*side), Vector3(0.1*side, BOARD_HEIGHT, 0)))
			for face in faces:
				add_text(letters, face.translated_local(Vector3(0, ROW, 0)), station, BOARD_SIZE.x-0.2)
			found.append({ faces = faces, position = Vector3(p.x, frame.origin.y, p.y), name = station_sign.name })
		elif station != "":
			shapes.color = STEEL
			for x in [ -0.8, 0.8 ]:
				shapes.add_box(Vector3(x, 0.5*PLATE_HEIGHT, 0), Vector3(0.07, PLATE_HEIGHT, 0.07))
			shapes.color = PANEL
			shapes.add_box(Vector3(0, PLATE_HEIGHT, 0), Vector3(PLATE_SIZE.x, PLATE_SIZE.y, 0.1))
			for side in [ 0, 1 ]:
				add_text(letters, frame*Transform3D(Basis(Vector3.UP, PI*side), Vector3(0, PLATE_HEIGHT, 0.06 if side == 0 else -0.06)), station, PLATE_SIZE.x-0.2)
	shapes.frame = Transform3D.IDENTITY
	return { mesh = letters.commit(name_material, shapes.commit(material)), boards = found, scale = scale }

# Writes a line around the middle of a face, and squeezes long ones to the width in meters
static func add_text(shapes, face: Transform3D, line: String, width: float):
	if line == "":
		return
	var text = Text.get_text(line)
	var place = face*Transform3D(Basis.IDENTITY.scaled(Vector3(min(LETTER_SCALE, width/max(text.width, 0.01)), LETTER_SCALE, 1.0)), Vector3.ZERO)
	var normal = face.basis.z.normalized()
	for p in text.vertices:
		shapes.vertices.append(place*p)
		shapes.normals.append(normal)
		shapes.colors.append(Color.WHITE)
		shapes.uvs.append(Vector2.ZERO)
		shapes.uv2s.append(Vector2.ZERO)

static func add_slab(shapes, slab: Dictionary, terrain, scale: float, has_paint: bool):
	var count = slab.points.size()
	var tops = range(count).map(func(i): return Vector3(slab.points[i].x, terrain.ground_at(slab.points[i])+slab.lifts[i], slab.points[i].y))
	var inside = Vector3(0, -1000, 0)
	var triangles = Geometry2D.triangulate_polygon(slab.points)
	shapes.color = CONCRETE
	for i in range(0, triangles.size(), 3):
		shapes.add_triangle(tops[triangles[i]], tops[triangles[i+1]], tops[triangles[i+2]], Vector3.UP, Vector3.UP, Vector3.UP)
	for i in range(count):
		var j = (i+1)%count
		var side = slab.points[j]-slab.points[i]
		var outward = Vector3(side.y, 0, -side.x).normalized()
		# Raised platforms end in a slab, and others reach into the ground
		var bottoms = [ i, j ].map(func(k): return tops[k]-Vector3(0, (THICKNESS if slab.lifts[k] > 2.0*scale else 0.5)*scale+(0.0 if slab.lifts[k] > 2.0*scale else slab.lifts[k]), 0))
		shapes.add_triangle(tops[i], tops[j], bottoms[1], outward, outward, outward)
		shapes.add_triangle(tops[i], bottoms[1], bottoms[0], outward, outward, outward)
	if slab.lifts[0] > 2.0*scale:
		for i in range(0, triangles.size(), 3):
			var corners = range(3).map(func(k): return tops[triangles[i+k]]-Vector3(0, THICKNESS*scale, 0))
			shapes.add_triangle(corners[0], corners[1], corners[2], Vector3.DOWN, Vector3.DOWN, Vector3.DOWN)
	shapes.color = CONCRETE
	for i in range(0, slab.skirt.size(), 3):
		var normal = -(slab.skirt[i+1]-slab.skirt[i]).cross(slab.skirt[i+2]-slab.skirt[i]).normalized()
		shapes.add_triangle(slab.skirt[i], slab.skirt[i+1], slab.skirt[i+2], normal, normal, normal)
	shapes.color = WARNING_YELLOW
	for i in slab.edges if has_paint else [ ]:
		var j = (i+1)%count
		var side = slab.points[j]-slab.points[i]
		var inward = Vector3(-side.y, 0, side.x).normalized()*scale
		var up = Vector3(0, 0.015*scale, 0)
		var corners = [ tops[i]+0.1*inward+up, tops[j]+0.1*inward+up, tops[j]+(0.1+EDGE_WIDTH)*inward+up, tops[i]+(0.1+EDGE_WIDTH)*inward+up ]
		shapes.add_triangle(corners[0], corners[1], corners[2], Vector3.UP, Vector3.UP, Vector3.UP)
		shapes.add_triangle(corners[0], corners[2], corners[3], Vector3.UP, Vector3.UP, Vector3.UP)

# Draws the ramps of walkways.gd
static func add_ramps(shapes, data):
	shapes.color = CONCRETE
	var ramps = Terrain.raise(data.road_network.ramps.duplicate(), data.terrain.grid, data.terrain.size)
	for i in range(0, ramps.size(), 3):
		var normal = -(ramps[i+1]-ramps[i]).cross(ramps[i+2]-ramps[i]).normalized()
		shapes.add_triangle(ramps[i], ramps[i+1], ramps[i+2], normal, normal, normal)

# Returns triangles that people walk on
static func collision_faces(data) -> PackedVector3Array:
	var shapes = Shapes.new()
	for slab in data.road_network.platforms.slabs:
		add_slab(shapes, slab, data.terrain, data.road_network.scale, false)
	add_ramps(shapes, data)
	return shapes.vertices

func _process(delta):
	wait -= delta
	if wait > 0.0 or !is_near or boards.is_empty() or mesh == null:
		return
	wait = REFRESH_SECONDS
	var trains = get_tree().get_first_node_in_group(SCHEDULED)
	var texts = boards.map(func(board): return _get_face_texts(board, trains.find_arrival(get_parent().position+board.position, board.name) if trains != null else { }))
	if texts == shown_texts:
		return
	shown_texts = texts
	var letters = Shapes.new()
	for i in range(boards.size()):
		for j in range(boards[i].faces.size()):
			var face = boards[i].faces[j]
			var lines = texts[i][j].split("\n")
			for row in range(lines.size()):
				add_text(letters, face.translated_local(Vector3(0, -ROW*(row if lines.size() > 1 else 0.5), 0)), lines[row], BOARD_SIZE.x-0.2)
	if !has_node("Times"):
		var node = MeshInstance3D.new()
		node.name = "Times"
		add_child(node)
	$Times.mesh = letters.commit(time_material)

# Both faces of a board point to the track, which is on the left of one and on the right of the other
func _get_face_texts(board: Dictionary, arrival: Dictionary) -> Array:
	return board.faces.map(func(face): return get_arrival_text(arrival, 0.0 if arrival.is_empty() else arrival.toward.dot(face.basis.x)))

# Takes what find_arrival of trains.gd returns, and a side above zero for a track on the right
static func get_arrival_text(arrival: Dictionary, side: float = 0.0) -> String:
	if arrival.is_empty():
		return IDLE_TEXT
	var time = "Now boarding" if arrival.is_here else get_time_text(arrival.seconds)
	var track = "Track "+arrival.track if arrival.track != "" else ""
	if side != 0.0:
		time = (time+"  "+track+" »" if side > 0.0 else "« "+track+"  "+time).replace("  »", " »").replace("«  ", "« ")
	return "To "+SignNames.shorten(arrival.to, 24)+"\n"+time if arrival.to != "" else time

static func get_time_text(seconds: float) -> String:
	if seconds < 10.0:
		return "Arriving"
	return "%d s" % (10*roundi(0.1*seconds)) if seconds < 95.0 else "%d min" % roundi(seconds/60.0)
