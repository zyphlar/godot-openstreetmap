extends StaticBody3D

@export var ground : bool = true
@export var walls : bool = true
@export var bridges : bool = true

const Bridges = preload("res://addons/openstreetmap/bridges.gd")
const Terrain = preload("res://addons/openstreetmap/terrain.gd")
const Passages = preload("res://addons/openstreetmap/passages.gd")
const Barriers = preload("res://addons/openstreetmap/barriers.gd")
const Airfields = preload("res://addons/openstreetmap/airfields.gd")
const Platforms = preload("res://addons/openstreetmap/platforms.gd")

# Tiles overlap a little to leave no seams between them
const OVERLAP = 0.1
const THICKNESS = 10.0
# Roofs have a layer of their own, because roads on bridges may pass right above low ones. People and aircraft add it to their collision mask
const ROOF_LAYER = 2

# Tiles this close to the center get their shapes, because making them takes long. Measured in units
const REACH = 220.0

# Shapes that wait until the center comes closer, with the ground first
var waiting = [ ]
var center = null

func _ready():
	clear()

# Vehicles may stand on a tile before its data arrives
func clear():
	waiting = [ ]
	center = null
	show_ground(PackedVector3Array())
	$Walls.shape = null
	if has_node("Bridges"):
		$Bridges.shape = null
	if has_node("Roofs"):
		$Roofs/Shape.shape = null

func update_data(data):
	show_built(build(data))

# Tiles call this outside the main thread, so it only returns the faces
func build(data) -> Dictionary:
	return { ground = ground_faces(data.road_network, data.terrain), bridges = Bridges.collision_faces(data.road_network, data.terrain) if bridges else PackedVector3Array(), walls = wall_faces(data.buildings)+artwork_faces(data)+Barriers.collision_faces(data.road_network.barriers, data.terrain, data.road_network.scale)+Platforms.collision_faces(data)+Airfields.collision_faces(data.road_network.pads) if walls else PackedVector3Array(), roofs = roof_faces(data.buildings, data.road_network.scale) if walls else PackedVector3Array() }

# Returns no triangles for flat tiles without openings and water
static func ground_faces(network: Dictionary, terrain) -> PackedVector3Array:
	var triangles = network.ground
	var faces = network.water_faces.duplicate()
	if triangles.is_empty() and faces.is_empty() and !terrain.grid.is_empty():
		return Terrain.ground_faces(terrain.grid, terrain.size)
	for p in triangles:
		faces.append(Vector3(p.x, 0, p.y))
	if !faces.is_empty() and !terrain.grid.is_empty():
		var arrays = [ ]
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = faces
		arrays[Mesh.ARRAY_NORMAL] = faces.duplicate()
		return terrain.drape(arrays)[Mesh.ARRAY_VERTEX]
	return faces

# Streets below the ground need openings, and everywhere else a solid block is safer
func show_ground(faces: PackedVector3Array):
	if !ground:
		return
	if faces.is_empty():
		if !($Ground.shape is BoxShape3D):
			$Ground.shape = BoxShape3D.new()
			$Ground.shape.size = Vector3(osm.TILE_SIZE+OVERLAP, THICKNESS, osm.TILE_SIZE+OVERLAP)
			$Ground.position = Vector3(0.5*osm.TILE_SIZE, -0.5*THICKNESS, 0.5*osm.TILE_SIZE)
	else:
		$Ground.shape = get_shape(faces)
		$Ground.position = Vector3.ZERO

func show_built(built):
	waiting = [ show_ground.bind(built.ground) ]
	if bridges:
		waiting.append(show_bridges.bind(built.bridges))
	if walls:
		waiting.append(show_walls.bind(built.walls))
		waiting.append(show_roofs.bind(built.roofs))
	show_waiting()

func set_center(p: Vector2):
	center = p
	if !waiting.is_empty():
		show_waiting()

# Makes everything at once below the center, and one shape in a frame before the center gets there
func show_waiting():
	var distance = 0.0 if center == null else center.distance_to(center.clamp(Vector2.ZERO, osm.TILE_SIZE*Vector2.ONE))
	while !waiting.is_empty() and distance < REACH:
		waiting.pop_front().call()
		if distance > 0.0:
			break

func show_bridges(faces: PackedVector3Array):
	if !has_node("Bridges"):
		var node = CollisionShape3D.new()
		node.name = "Bridges"
		add_child(node)
	$Bridges.shape = get_shape(faces)

func show_walls(faces: PackedVector3Array):
	$Walls.shape = get_shape(faces)

func show_roofs(faces: PackedVector3Array):
	if !has_node("Roofs"):
		var body = StaticBody3D.new()
		body.name = "Roofs"
		body.collision_layer = ROOF_LAYER
		body.collision_mask = 0
		var shape = CollisionShape3D.new()
		shape.name = "Shape"
		body.add_child(shape)
		add_child(body)
	$Roofs/Shape.shape = get_shape(faces)

static func get_shape(faces: PackedVector3Array) -> Shape3D:
	if faces.is_empty():
		return null
	var shape = ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	return shape

# Statues and other artwork on the ground stop vehicles and people like a pillar
static func artwork_faces(data) -> PackedVector3Array:
	var faces = PackedVector3Array()
	for artwork in data.artworks:
		if artwork.bottom > 0 or artwork.on_wall:
			continue
		var half = clamp(0.2*artwork.height, 0.2*data.road_network.scale, 1.2*data.road_network.scale)
		for i in range(4):
			var from = artwork.position+half*Vector2(1, 1).rotated(0.5*PI*i)
			var to = artwork.position+half*Vector2(1, 1).rotated(0.5*PI*(i+1))
			for corner in [ [ from, 0 ], [ from, 3 ], [ to, 0 ], [ from, 3 ], [ to, 3 ], [ to, 0 ] ]:
				faces.append(Vector3(corner[0].x, corner[1]+artwork.get("base", 0.0), corner[0].y))
	return faces

# Walls end at the eave because roads on bridges may pass above low buildings
static func wall_faces(buildings: Array) -> PackedVector3Array:
	var faces = PackedVector3Array()
	for b in buildings:
		# Vehicles and people pass below raised parts and over bare footprints
		if b.bottom > 3.0 or b.eave < 0.5 or b.get("is_open", false):
			continue
		var bottom = b.bottom-(b.get("foundation", 0.0) if b.bottom <= 0.0 else 0.0)
		for polygon in [ b.points ]+b.holes:
			var p1 = polygon[-1]
			for p2 in polygon:
				for wall in Passages.solid_walls(p1, p2, bottom, b.eave, b.get("openings", [ ])):
					var from = wall[0]
					var to = wall[1]
					var corners = [ Vector3(from.x, wall[2], from.y), Vector3(from.x, wall[3], from.y), Vector3(to.x, wall[2], to.y), Vector3(to.x, wall[3], to.y) ]
					# People also walk into the walls of a hall from the inside
					for i in [ 0, 1, 2, 1, 3, 2, 0, 2, 1, 1, 2, 3 ] if b.get("is_hall", false) else [ 0, 1, 2, 1, 3, 2 ]:
						faces.append(corners[i]+Vector3(0, b.get("base", 0.0), 0))
				p1 = p2
	return faces

# Nobody jumps through a ceiling or a canopy from below
static func roof_faces(buildings: Array, scale: float) -> PackedVector3Array:
	var faces = PackedVector3Array()
	for b in buildings:
		if b.get("is_open", false):
			continue
		var base = Vector3(0, b.get("base", 0.0), 0)
		for p in Passages.ceiling_faces(b, scale):
			faces.append(p+base)
		if base == Vector3.ZERO:
			faces.append_array(b.roof_vertices)
		else:
			for p in b.roof_vertices:
				faces.append(p+base)
	return faces
