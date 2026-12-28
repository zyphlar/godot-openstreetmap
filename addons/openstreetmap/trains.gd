extends Node3D

# Lets a train pass every now and then, and closes the crossings in time. traffic.gd adds this and asks is_closed for its cars

const Lanes = preload("res://addons/openstreetmap/traffic_lanes.gd")
const Models = preload("res://addons/openstreetmap/train_models.gd")

# Seconds between two trains, and the first one comes sooner
@export var pause_min : float = 60.0
@export var pause_max : float = 150.0
@export var first_pause : float = 20.0
var material : Material

# These are in scene units
const MIN_ROUTE = 450.0
const MAX_ROUTE = 4000.0
# Trains come from and go to places that are farther away than this
const HIDDEN_DISTANCE = 170.0
const JOIN_DISTANCE = 1.2
# Seconds from the first blink until the train arrives, and until the arms start to move and are down
const WARNING = 15.0
const ARM_DELAY = 3.0
const ARM_SECONDS = 5.0
const BLINK_SECONDS = 0.5
const BRAKING = 5.0
const ACCELERATION = 1.5
# How far an open arm turns up
const OPEN_ANGLE = 1.5
const MAX_ARM_PARTS = 900
const MAX_LAMPS = 240
const MAX_CARS = 24
const RED = 4.0
const WHITE = 0.0

# The way of the train with every node on it, in the space of the map
class Route:
	var points = PackedVector3Array()
	var lengths = PackedFloat32Array()
	# Distances and OSM nodes
	var nodes = [ ]
	var visited = { }

	func add(rail, origin: Vector3, forward: bool):
		var from = 0.0 if lengths.is_empty() else lengths[-1]
		if !points.is_empty():
			from += points[-1].distance_to((rail.points[0] if forward else rail.points[-1])+origin)
		var count = rail.points.size()
		for i in range(count):
			var p = rail.points[i if forward else count-1-i]+origin
			if points.is_empty() or p.distance_to(points[-1]) > 0.01:
				lengths.append(0.0 if points.is_empty() else lengths[-1]+p.distance_to(points[-1]))
				points.append(p)
		for node in rail.nodes if forward else reversed(rail.nodes):
			nodes.append([ from+(node[0] if forward else rail.lengths[-1]-node[0]), node[1] ])
		visited[rail.id] = true

	static func reversed(list: Array) -> Array:
		var result = list.duplicate()
		result.reverse()
		return result

	func reverse():
		var length = lengths[-1]
		points.reverse()
		lengths = Lanes.lengths_of(points)
		nodes = reversed(nodes.map(func(node): return [ length-node[0], node[1] ]))

var route : Route = null
# Models from the front to the back, with their distance behind the nose and their colors
var cars = [ ]
var bodies = [ ]
var length = 0.0
var head = 0.0
var speed = 0.0
var cruising_speed = 0.0
var pause = 0.0
var unseen = 0.0
# OSM nodes on tracks where a train comes, with the seconds since the first blink
var closed = { }
# Where those nodes are, each with the direction of the track
var closed_places = [ ]
# Lamps and arms of the crossings by tile
var equipment = { }
var is_moving = true
var meshes = { }
var time = 0.0
var random = RandomNumberGenerator.new()
@onready var map = get_parent().get_parent()

func _ready():
	random.randomize()
	pause = first_pause
	for model in Models.CARS:
		meshes[model] = add_mesh(Models.make(model, material), MAX_CARS)
	meshes.arm = add_mesh(Models.arm(material), MAX_ARM_PARTS)
	meshes.lamp = add_mesh(Models.lamp(material), MAX_LAMPS)

func add_mesh(mesh: Mesh, count: int) -> MultiMesh:
	var instance = MultiMeshInstance3D.new()
	var multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.use_colors = true
	multimesh.mesh = mesh
	multimesh.instance_count = count
	multimesh.visible_instance_count = 0
	# The compatibility renderer drops the colors of the mesh without these
	for i in range(count):
		multimesh.set_instance_color(i, Color.WHITE)
	multimesh.custom_aabb = AABB(Vector3(-100000, -1000, -100000), Vector3(200000, 2000, 200000))
	instance.multimesh = multimesh
	add_child(instance)
	return multimesh

# Call this after the scene moved to another place
func clear():
	remove_train()
	equipment.clear()
	pause = first_pause

# Cars and people wait while this is true for any of the tracks they're about to cross
func is_closed(tracks: Array) -> bool:
	return tracks.any(func(ref): return closed.has(ref))

func _process(delta):
	delta = min(delta, 0.1)
	time += delta
	if route == null:
		pause -= delta
		if pause < 0.0 and !map.is_center_missing():
			pause = 5.0
			start_train()
	else:
		move_train(delta)
	draw_train()
	update_equipment(delta)

func start_train():
	var tiles = get_parent().loaded_tiles().filter(func(tile): return !tile.data.traffic.rails.is_empty())
	if tiles.is_empty():
		return
	var center = Vector3(map.center.x, 0, map.center.y)
	for attempt in range(6):
		var tile = tiles[random.randi()%tiles.size()]
		var rail = tile.data.traffic.rails[random.randi()%tile.data.traffic.rails.size()]
		var option = Route.new()
		option.add(rail, tile.position, random.randf() < 0.5)
		for end in range(2):
			extend_route(option)
			option.reverse()
		var ends = [ option.points[0], option.points[-1] ]
		if option.lengths[-1] > MIN_ROUTE and ends.all(func(p): return Vector2(p.x-center.x, p.z-center.z).length() > HIDDEN_DISTANCE):
			route = option
			make_train(rail)
			return

func make_train(rail):
	var scale_factor = osm.units_per_meter(int(map.y))
	cruising_speed = rail.speed*scale_factor
	speed = cruising_speed
	cars = [ ]
	length = 0.0
	unseen = 0.0
	var tint = [ 4, 5, 6, 1, 8 ][random.randi()%5]
	for model in Models.compose(rail.kind, random):
		var size = Models.CARS[model][0]*scale_factor
		var colors = [ 0, 4, 5, 13, 3, 6, 8, 2 ]
		cars.append({ model = model, at = length, size = size, is_flipped = Models.CARS[model][3] and !cars.is_empty(), custom = Color(0, tint if Models.CARS[model][4] else colors[random.randi()%colors.size()], -1, 0) })
		length += size+Models.COUPLING*scale_factor
	# The crossings at the start close in time as well
	head = -cruising_speed*WARNING

func remove_train():
	route = null
	closed.clear()
	closed_places.clear()
	for body in bodies:
		body.queue_free()
	bodies.clear()
	cars = [ ]
	pause = random.randf_range(pause_min, pause_max)

# Follows the straightest track until the loaded map ends
func extend_route(option: Route):
	var tiles = get_parent().loaded_tiles()
	while option.lengths[-1] < MAX_ROUTE or option == route:
		var end = option.points[-1]
		var ahead = (end-option.points[-2]).normalized()
		var best = null
		var straightest = 0.9
		for tile in tiles:
			var local = end-tile.position
			if local.x < -5 or local.z < -5 or local.x > osm.TILE_SIZE+5 or local.z > osm.TILE_SIZE+5:
				continue
			var cell = Lanes.cell_of(local)
			for x in range(-1, 2):
				for y in range(-1, 2):
					for entry in tile.data.traffic.rail_ends.get(cell+Vector2i(x, y), [ ]):
						var rail = entry[0]
						var from = 0 if entry[1] else rail.points.size()-1
						if option.visited.has(rail.id) or rail.points[from].distance_to(local) > JOIN_DISTANCE:
							continue
						var along = (rail.points[from+(1 if entry[1] else -1)]-rail.points[from]).normalized().dot(ahead)
						if along > straightest:
							straightest = along
							best = [ rail, tile.position, entry[1] ]
		if best == null:
			return
		option.add(best[0], best[1], best[2])

func move_train(delta):
	# Tiles that load meanwhile make the route longer
	if head > route.lengths[-1]-300.0 and Engine.get_process_frames()%30 == 0:
		extend_route(route)
	var limit = cruising_speed
	var obstacles = get_parent().find_obstacles()
	for ahead in range(0, 90, 3) if head > 0.0 and !obstacles.is_empty() else [ ]:
		if head+ahead > route.lengths[-1]:
			break
		var place = place_at(head+ahead)
		if obstacles.any(func(obstacle): return abs(obstacle.place.y-place.y) < 4.0 and Vector2(obstacle.place.x-place.x, obstacle.place.z-place.z).length() < 4.2):
			limit = min(limit, sqrt(2.0*BRAKING*max(0.0, ahead-7.0)))
			break
	speed = move_toward(speed, limit, (1.4*BRAKING if limit < speed else ACCELERATION)*delta)
	head += speed*delta
	var warned = { }
	closed_places.clear()
	for node in route.nodes:
		if node[0] > head-length-4.0 and node[0] < head+WARNING*cruising_speed:
			warned[node[1]] = closed.get(node[1], 0.0)+delta
			closed_places.append([ place_at(node[0]), (place_at(node[0]+1.0)-place_at(node[0]-1.0)).normalized() ])
	if warned.size() != closed.size() or !warned.has_all(closed.keys()):
		is_moving = true
	closed = warned
	unseen = 0.0 if head < 0.0 or cars.any(func(car): return car.get("is_visible", true)) else unseen+delta
	if head-length > route.lengths[-1] or unseen > 10.0:
		remove_train()

func place_at(distance: float) -> Vector3:
	return Lanes.place_at(route.points, route.lengths, clamp(distance, 0.0, route.lengths[-1]))

func draw_train():
	var counts = { }
	var tiles = get_parent().loaded_tiles() if route != null else [ ]
	var scale_factor = osm.units_per_meter(int(map.y))
	for car in cars:
		# Both ends of a car rest on wheels that follow the track
		var inset = 0.18*car.size
		var front = head-car.at-inset
		var back = head-car.at-car.size+inset
		car.is_visible = false
		if back < 0.0 or front > route.lengths[-1]:
			continue
		var places = [ place_at(front), place_at(back) ]
		var middle = 0.5*(places[0]+places[1])
		if places[0].distance_to(places[1]) < 0.1 or !tiles.any(func(tile): return Rect2(tile.position.x, tile.position.z, osm.TILE_SIZE, osm.TILE_SIZE).has_point(Vector2(middle.x, middle.z))):
			continue
		car.is_visible = true
		var direction = (places[1]-places[0] if car.is_flipped else places[0]-places[1]).normalized()
		car.place = Transform3D(Basis.looking_at(direction).scaled(scale_factor*Vector3.ONE), middle)
		var index = counts.get(car.model, 0)
		counts[car.model] = index+1
		meshes[car.model].set_instance_transform(index, car.place)
		meshes[car.model].set_instance_custom_data(index, car.custom)
	for model in Models.CARS:
		meshes[model].visible_instance_count = counts.get(model, 0)

# Collects the lamps and arms of new tiles
func update_equipment(delta):
	var tiles = get_parent().loaded_tiles()
	for tile in equipment.keys():
		if !is_instance_valid(tile) or !(tile in tiles) or !is_same(equipment[tile].data, tile.data):
			equipment.erase(tile)
			is_moving = true
	for tile in tiles:
		if equipment.has(tile):
			continue
		var signs = [ ]
		for railway_sign in tile.data.road_network.signs:
			if railway_sign.kind == "railway" and railway_sign.has_lights:
				var ahead = Vector3(railway_sign.direction.x, 0, railway_sign.direction.y)
				var frame = Transform3D(Basis(ahead.cross(Vector3.UP), Vector3.UP, -ahead).scaled(tile.data.road_network.scale*Vector3.ONE), tile.position+Vector3(railway_sign.position.x, railway_sign.height+tile.data.terrain.ground_at(railway_sign.position), railway_sign.position.y))
				signs.append({ frame = frame, tracks = railway_sign.tracks, reach = railway_sign.reach, side = railway_sign.side, turn = 1.0 })
		equipment[tile] = { data = tile.data, signs = signs }
		is_moving = true
	var lamps = 0
	var parts = 0
	var is_busy = false
	for tile in equipment:
		for railway_sign in equipment[tile].signs:
			var seconds = 0.0
			for ref in railway_sign.tracks:
				seconds = max(seconds, closed.get(ref, 0.0))
			if seconds > 0.0 and lamps < MAX_LAMPS:
				var side = -1.0 if fmod(time, 2.0*BLINK_SECONDS) < BLINK_SECONDS else 1.0
				meshes.lamp.set_instance_transform(lamps, railway_sign.frame*Transform3D(Basis.IDENTITY, Vector3(0.42*side, Models.LAMP_HEIGHT, 0.09)))
				meshes.lamp.set_instance_custom_data(lamps, Color(0, 0, 0, 1))
				lamps += 1
			var target = 0.0 if seconds > ARM_DELAY else 1.0
			if railway_sign.turn != target:
				railway_sign.turn = move_toward(railway_sign.turn, target, delta/ARM_SECONDS)
				is_busy = true
	meshes.lamp.visible_instance_count = lamps
	if !is_moving and !is_busy:
		return
	is_moving = is_busy
	for tile in equipment:
		for railway_sign in equipment[tile].signs:
			var angle = OPEN_ANGLE*smoothstep(0.0, 1.0, railway_sign.turn)
			var turn = Transform3D(Basis(Vector3.BACK, angle if railway_sign.side > 0 else PI-angle), Vector3(0, Models.ARM_HEIGHT, -0.12))
			for i in range(ceili(railway_sign.reach)):
				if parts >= MAX_ARM_PARTS:
					break
				meshes.arm.set_instance_transform(parts, railway_sign.frame*turn*Transform3D(Basis.IDENTITY, Vector3(i+0.5, 0, 0)))
				meshes.arm.set_instance_custom_data(parts, Color(0, RED if i%2 == 0 else WHITE, 0, 0))
				parts += 1
	meshes.arm.visible_instance_count = parts

# The parts of a train near an obstacle are solid
func _physics_process(_delta):
	var count = 0
	if route != null:
		var obstacles = get_parent().find_obstacles()
		for car in cars:
			if !car.get("is_visible", false) or !obstacles.any(func(obstacle): return obstacle.place.distance_to(car.place.origin) < 60.0):
				continue
			if count == bodies.size():
				bodies.append(make_body())
			var size = Models.CARS[car.model]
			var factor = car.place.basis.get_scale().x
			bodies[count].get_child(0).shape.size = factor*Vector3(size[1], size[2]-0.4, size[0])
			bodies[count].get_child(0).position.y = factor*(0.5*size[2]+0.2)
			bodies[count].transform = Transform3D(car.place.basis.orthonormalized(), car.place.origin)
			count += 1
	while bodies.size() > count:
		bodies.pop_back().queue_free()

func make_body() -> AnimatableBody3D:
	var body = AnimatableBody3D.new()
	body.sync_to_physics = false
	var shape = CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	body.add_child(shape)
	add_child(body)
	return body
