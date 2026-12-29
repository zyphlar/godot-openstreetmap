extends Node3D

# Finds the mapped bike racks of a tile and draws their stands. Call bicycle_place for a spot where a bicycle leans on one

const Shapes = preload("res://addons/openstreetmap/shapes.gd")
const Network = preload("res://addons/openstreetmap/road_network.gd")
const Parking = preload("res://addons/openstreetmap/parking.gd")

@export var material : Material

# The shape of every value of the bicycle_parking tag that isn't a hoop
const KINDS = { "bollard": "post", "lockers": "locker", "tree": "", "building": "", "floor": "", "informal": "", "handlebar_holder": "post" }
# Sizes are in meters
const SPACING = 0.9
const BICYCLE_LENGTH = 1.8
const ROW_DISTANCE = 3.2
# Racks on points and on areas have this many stands at most, and two bicycles share one
const MAX_STANDS = 10
const MAX_AREA_STANDS = 60
# Racks turn toward a road that is closer than this
const ROAD_DISTANCE = 25.0
# Racks on a roadway move this far beyond its curb
const CURB_DISTANCE = 0.6
# Bicycles lean beside the hoop
const SIDE = 0.24
# Only tiles this close to the center draw their racks, in units
const REACH = 160.0

const STEEL = Color(0.33, 0.35, 0.37)
const LOCKER = Color(0.45, 0.5, 0.48)

static var meshes = { }

var is_near = true

# Returns the racks in tile units. The network needs its finished pieces, because racks stay off the lanes
static func find_racks(network: Dictionary, nodes: Dictionary, node_tags: Dictionary, ways: Dictionary, rect: Rect2, scale: float, buildings: Array) -> Array:
	var result = [ ]
	for id in node_tags:
		if is_drawn(node_tags[id]) and rect.has_point(nodes[id]):
			result.append(_make_rack("node/%s" % id, node_tags[id], nodes[id], 0.0))
	for id in ways:
		if !is_drawn(ways[id].tags) or ways[id].refs.size() < 4:
			continue
		var points = Network._points(ways[id].refs.slice(1), nodes)
		var corners = Parking._rectangle(points)
		if corners.size() != 4:
			if rect.has_point(Network._box(points).get_center()):
				result.append(_make_rack("way/%s" % id, ways[id].tags, Network._box(points).get_center(), 0.0))
			continue
		var middle = 0.5*(corners[0]+corners[2])
		if rect.has_point(middle):
			var long = corners[1]-corners[0]
			var wide = corners[2]-corners[1]
			if wide.length() > long.length():
				var turned = long
				long = wide
				wide = turned
			var rack = _make_rack("way/%s" % id, ways[id].tags, middle, long.angle())
			var most = max(1, floori(long.length()/(SPACING*scale)))
			rack.rows = clampi(floori((wide.length()/scale+ROW_DISTANCE-BICYCLE_LENGTH)/ROW_DISTANCE), 1, 5)
			var stands = min(rack.stands if ways[id].tags.has("capacity") else most*rack.rows, MAX_AREA_STANDS)
			rack.stands = clampi(ceili(float(stands)/rack.rows), 1, most)
			rack.is_area = true
			result.append(rack)
	result = result.filter(func(rack): return !buildings.any(func(building): return building.bottom < 2.0*scale and Geometry2D.is_point_in_polygon(rack.position, building.points)))
	var roads = _find_roads(network, scale)
	result = result.filter(func(rack): return _face_road(rack, roads, scale))
	return result

static func is_drawn(tags: Dictionary) -> bool:
	if tags.get("amenity", "") != "bicycle_parking" or KINDS.get(tags.get("bicycle_parking", ""), "hoop") == "":
		return false
	return !(tags.get("location", "") in [ "underground", "roof", "rooftop" ]) and tags.get("indoor", "no") == "no" and int(tags.get("layer", "0")) == 0 and int(tags.get("level", "0")) == 0

static func _make_rack(id: String, tags: Dictionary, position: Vector2, angle: float) -> Dictionary:
	var capacity = int(tags.get("capacity", "2"))
	return { id = id, position = position, angle = angle, kind = KINDS.get(tags.get("bicycle_parking", ""), "hoop"), stands = max(1, ceili(0.5*capacity)), rows = 1, is_area = false }

# Lists the roads that racks may turn toward, with a box around each
static func _find_roads(network: Dictionary, scale: float) -> Array:
	var result = [ ]
	for piece in network.pieces:
		if piece.level > Network.PATH and piece.positions.size() > 1 and piece.positions[0].distance_to(piece.positions[-1]) > 0.01:
			result.append({ piece = piece, box = Network._box(piece.positions).grow(ROAD_DISTANCE*scale) })
	return result

# Turns a rack along the closest road and moves it off the lanes. Returns false for racks that no curb has room for
static func _face_road(rack: Dictionary, roads: Array, scale: float) -> bool:
	if rack.is_area:
		return true
	rack.stands = min(rack.stands, MAX_STANDS)
	rack.angle = 0.1*(hash(rack.id)%63)
	for i in range(3):
		var place = _closest_road(rack.position, roads, scale)
		if place == null:
			return true
		rack.angle = place.along.angle()
		if place.gap >= 0.0:
			return true
		rack.position += (CURB_DISTANCE*scale+(0.5*BICYCLE_LENGTH*scale if rack.stands > 1 else 0.0)-place.gap)*place.outward
	return false

# Returns the direction of the closest roadway, and the distance to its curb, which is negative on it
static func _closest_road(p: Vector2, roads: Array, scale: float):
	var best = null
	for road in roads:
		if !road.box.has_point(p):
			continue
		var piece = road.piece
		for i in range(piece.positions.size()-1):
			var from = piece.positions[i]
			var along = piece.positions[i+1]-from
			if along.length_squared() < 0.0001:
				continue
			var t = (p-from).dot(along)/along.length_squared()
			var beyond = max(-t, t-1.0, 0.0)*along.length()
			t = clamp(t, 0.0, 1.0)
			if beyond > 0.5*scale or abs(lerp(piece.heights[i], piece.heights[i+1], t)) > 2.0*scale:
				continue
			var right = Network._normal(along.normalized())
			var offset = (p-from-t*along).dot(right)
			var left_gap = lerp(piece.bounds[i][piece.roadway.x], piece.bounds[i+1][piece.roadway.x], t)-offset
			var right_gap = offset-lerp(piece.bounds[i][piece.roadway.y], piece.bounds[i+1][piece.roadway.y], t)
			var gap = max(left_gap, right_gap)
			if gap < ROAD_DISTANCE*scale and (best == null or gap < best.gap):
				best = { gap = gap, along = along.normalized(), outward = right if right_gap > left_gap else -right }
	return best

# Returns the places of all stands as a position and the angle of the bicycles
static func stand_places(rack: Dictionary, scale: float) -> Array:
	var along = Vector2.from_angle(rack.angle)
	var across = Vector2(-along.y, along.x)
	if rack.stands == 1 and rack.rows == 1:
		return [ [ rack.position, rack.angle ] ]
	var result = [ ]
	for row in range(rack.rows):
		for i in range(rack.stands):
			result.append([ rack.position+scale*((i-0.5*(rack.stands-1))*SPACING*along+(row-0.5*(rack.rows-1))*ROW_DISTANCE*across), rack.angle+0.5*PI ])
	return result

# Picks a stand by a number, and returns where a bicycle leans on it and its direction
static func bicycle_place(rack: Dictionary, number: int, scale: float) -> Dictionary:
	var places = stand_places(rack, scale)
	var place = places[number%places.size()]
	var direction = Vector2.from_angle(place[1])*(1 if number/places.size()%2 == 0 else -1)
	return { position = place[0]+SIDE*scale*Vector2(-direction.y, direction.x), direction = direction }

func clear():
	for c in get_children():
		c.multimesh.instance_count = 0

func update_data(data):
	visible = is_near
	var scale = data.road_network.scale
	var places = { "hoop": [ ], "post": [ ], "locker": [ ] }
	for rack in data.road_network.racks:
		places[rack.kind].append_array(stand_places(rack, scale))
	for kind in places:
		if places[kind].is_empty() and !has_node(kind):
			continue
		var stands = get_stands(kind)
		stands.instance_count = places[kind].size()
		for i in range(places[kind].size()):
			var p = places[kind][i][0]
			stands.set_instance_transform(i, Transform3D(Basis(Vector3.UP, -places[kind][i][1]).scaled(scale*Vector3.ONE), Vector3(p.x, data.terrain.ground_at(p), p.y)))

func set_center(p: Vector2):
	is_near = p.distance_to(p.clamp(Vector2.ZERO, osm.TILE_SIZE*Vector2.ONE)) < REACH
	visible = is_near

func get_stands(kind: String) -> MultiMesh:
	if !has_node(kind):
		var node = MultiMeshInstance3D.new()
		node.name = kind
		node.multimesh = MultiMesh.new()
		node.multimesh.transform_format = MultiMesh.TRANSFORM_3D
		if !meshes.has(kind):
			meshes[kind] = make_mesh(kind, material)
		node.multimesh.mesh = meshes[kind]
		add_child(node)
	return get_node(kind).multimesh

# Stands run along X and reach a little below the ground, which can slope. All tiles share these
static func make_mesh(kind: String, paint: Material) -> Mesh:
	var shapes = Shapes.new()
	shapes.uv = Vector2(0.6, 0.4)
	shapes.color = STEEL
	if kind == "hoop":
		var bend = 0.12
		var points = [ Vector3(-0.38, -0.25, 0), Vector3(-0.38, 0.8-bend, 0), Vector3(-0.38+bend, 0.8, 0), Vector3(0.38-bend, 0.8, 0), Vector3(0.38, 0.8-bend, 0), Vector3(0.38, -0.25, 0) ]
		shapes.add_tube(points, points.map(func(_p): return 0.028), 5)
	elif kind == "post":
		shapes.add_tube([ Vector3(0, -0.25, 0), Vector3(0, 0.9, 0) ], [ 0.05, 0.05 ], 6)
		shapes.add_tube([ Vector3(-0.22, 0.68, 0), Vector3(0.22, 0.68, 0) ], [ 0.022, 0.022 ], 5)
	else:
		shapes.uv = Vector2(0.1, 0.7)
		shapes.color = LOCKER
		shapes.add_box(Vector3(0, 0.5, 0), Vector3(1.9, 1.4, 0.84))
	return shapes.commit(paint)
