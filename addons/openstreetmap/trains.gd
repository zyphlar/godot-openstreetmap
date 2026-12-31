extends Node3D

# Lets a train pass every now and then, and closes the crossings in time. traffic.gd adds this and asks is_closed for its cars

const Route = preload("res://addons/openstreetmap/train_route.gd")
const Models = preload("res://addons/openstreetmap/train_models.gd")
const Sounds = preload("res://addons/openstreetmap/train_sounds.gd")
const Railways = preload("res://addons/openstreetmap/railways.gd")

# Trains that players drive are in this group. They need get_closing, which lists the nodes they come to and where those are
const DRIVEN = "driven_trains"

# Seconds between two trains, and the first one comes sooner
@export var pause_min : float = 60.0
@export var pause_max : float = 150.0
@export var first_pause : float = 20.0
# Light rail, trams and subways come this much more often
@export var passenger_factor : float = 0.4
var material : Material

# These are in scene units
const MIN_ROUTE = 450.0
const MAX_ROUTE = 4000.0
# Trains come from and go to places that are farther away than this
const HIDDEN_DISTANCE = 170.0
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
const MAX_DOORS = 64
# Seconds that doors take to open, and how long before the departure they start to close
const DOOR_SECONDS = 1.2
const CLOSING_SECONDS = 2.0
# Road users closer than this to the middle of the track are in the way
const USER_DISTANCE = 2.9
# After this many seconds a train ignores the road users in its way for a while
const PATIENCE = 14.0
const HURRY_SECONDS = 5.0
# Cars see a train in their street as places this far apart
const PLACE_STEP = 3.0
const HEARING_DISTANCE = 260.0
# Locomotives blow their horn this many seconds before a crossing
const HORN_SECONDS = 6.0
const RED = 4.0
# Cars that people can ride in
const PASSENGER_CARS = [ "coach", "tram" ]
const STATION_SECONDS = 20.0
const STATION_BRAKING = 2.0
# Stations are often mapped beside the track, and several stops this close along it are the same one
const STATION_REACH = 45.0
const STATION_SPACING = 130.0
const SCHEDULED = "scheduled_trains"
const WHITE = 0.0

var route : Route = null
# Places of the nose where the train stops at a station, and the last one that it left
var stops = [ ]
var last_stop = -INF
# Seconds that it still stands at a station
var dwell = 0.0
# How far the doors are open from 0 to 1
var door_opening = 0.0
# The node that carries the player on this train. It needs is_driven
var seat = null
var kind = ""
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
# Cars in the same street brake for these places along the train
var street_places = [ ]
# Seconds since something blocked the track
var waited = 0.0
# Seconds that the train still ignores road users
var hurry = 0.0
# Lamps and arms of the crossings by tile
var equipment = { }
var is_moving = true
var meshes = { }
var sounds = null
var time = 0.0
var random = RandomNumberGenerator.new()
@onready var map = get_parent().get_parent()

func _ready():
	random.randomize()
	# People inside a train would see it shake otherwise
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_to_group(SCHEDULED)
	pause = first_pause
	for model in Models.CARS:
		meshes[model] = add_mesh(Models.make(model, material, false), MAX_CARS)
	for model in PASSENGER_CARS:
		meshes[model+"_door"] = add_mesh(Models.door(model, material), MAX_DOORS)
	meshes.end_door = add_mesh(Models.end_door("coach", material), 2)
	meshes.arm = add_mesh(Models.arm(material), MAX_ARM_PARTS)
	meshes.lamp = add_mesh(Models.lamp(material), MAX_LAMPS)
	sounds = Sounds.new()
	sounds.reach = HEARING_DISTANCE
	add_child(sounds)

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
	door_opening = move_toward(door_opening, 1.0 if dwell > CLOSING_SECONDS else 0.0, delta/DOOR_SECONDS)
	draw_train()
	draw_doors()
	update_sounds()
	update_crossings(delta)
	update_equipment(delta)

func start_train():
	var tiles = get_parent().loaded_tiles().filter(func(tile): return tile.data.railways.rails.any(is_used))
	if tiles.is_empty():
		return
	var center = Vector3(map.center.x, 0, map.center.y)
	for attempt in range(6):
		var tile = tiles[random.randi()%tiles.size()]
		var rails = tile.data.railways.rails.filter(is_used)
		var rail = rails[random.randi()%rails.size()]
		var option = Route.new()
		option.add(rail, tile.position, random.randf() < 0.5)
		for end in range(2):
			extend_route(option, MAX_ROUTE)
			option.reverse()
		var ends = [ option.points[0], option.points[-1] ]
		if option.length() > MIN_ROUTE and ends.all(func(p): return Vector2(p.x-center.x, p.z-center.z).length() > HIDDEN_DISTANCE):
			route = option
			kind = rail.kind
			make_train(rail)
			find_stops()
			return

# Freight yards and sidings are for the players
static func is_used(rail: Dictionary) -> bool:
	return rail.is_main

func make_train(rail):
	var scale_factor = osm.units_per_meter(int(map.y))
	cruising_speed = rail.speed*scale_factor
	speed = cruising_speed
	cars = [ ]
	length = 0.0
	unseen = 0.0
	var tint = [ 4, 5, 6, 1, 8 ][random.randi()%5]
	for model in Models.compose(rail.kind, random, near_stops(route.points).size() > 0):
		var size = Models.CARS[model][0]*scale_factor
		var colors = [ 0, 4, 5, 13, 3, 6, 8, 2 ]
		cars.append({ model = model, at = length, size = size, is_flipped = Models.CARS[model][3] and !cars.is_empty(), custom = Color(0, tint if Models.CARS[model][4] else colors[random.randi()%colors.size()], -1, 0) })
		length += size+Models.COUPLING*scale_factor
	# The crossings at the start close in time as well
	head = -cruising_speed*WARNING
	stops = [ ]
	last_stop = -INF
	dwell = 0.0

func remove_train():
	route = null
	street_places.clear()
	for body in bodies:
		body.queue_free()
	bodies.clear()
	cars = [ ]
	pause = random.randf_range(pause_min, pause_max)*(1.0 if kind == "rail" else passenger_factor)

func has_passenger() -> bool:
	return is_instance_valid(seat) and seat.is_driven

func carries_people() -> bool:
	return cars.any(func(car): return car.model in PASSENGER_CARS)

# Tells whether the doors are open
func is_boarding() -> bool:
	return route != null and dwell > 0.0 and carries_people()

# Lists the distances along some points that are next to a station
func near_stops(points: PackedVector3Array) -> Array:
	var found = [ ]
	for tile in get_parent().loaded_tiles():
		for stop in tile.data.road_network.get("stops", [ ]):
			var place = Vector2(tile.position.x, tile.position.z)+stop
			var best = STATION_REACH
			var at = -1.0
			var along = 0.0
			for i in range(points.size()-1):
				var from = Vector2(points[i].x, points[i].z)
				var to = Vector2(points[i+1].x, points[i+1].z)
				var closest = Geometry2D.get_closest_point_to_segment(place, from, to)
				if closest.distance_to(place) < best:
					best = closest.distance_to(place)
					at = along+from.distance_to(closest)
				along += points[i].distance_to(points[i+1])
			if at >= 0.0:
				found.append(at)
	found.sort()
	return found

# The middle of the train stops at the station
func find_stops():
	if !carries_people():
		return
	for at in near_stops(route.points):
		var nose = at+0.5*length
		if nose < route.length() and nose > max(head+20.0, length) and !stops.any(func(stop): return abs(stop-nose) < STATION_SPACING) and abs(last_stop-nose) > STATION_SPACING:
			stops.append(nose)
	stops.sort()

# Goes on over tracks that the route doesn't have yet
func extend_route(option: Route, wanted_length: float):
	option.extend(get_parent().loaded_tiles(), wanted_length, func(rail): return is_used(rail) and !option.visited.has(rail.id))

func move_train(delta):
	# Tiles that load meanwhile make the route longer
	if head > route.length()-300.0 and Engine.get_process_frames()%30 == 0:
		extend_route(route, route.length()+osm.TILE_SIZE)
		find_stops()
	if dwell > 0.0:
		dwell -= delta
		speed = 0.0
		return
	var limit = min(cruising_speed, find_gap())
	if has_passenger():
		# Waits for more track instead of leaving the map with somebody on board
		limit = min(limit, sqrt(2.0*STATION_BRAKING*max(0.0, route.length()-head-5.0)))
	if !stops.is_empty():
		var rest = stops[0]-head
		if rest < 1.0:
			last_stop = stops.pop_front()
			dwell = STATION_SECONDS
		else:
			limit = min(limit, max(1.5, sqrt(2.0*STATION_BRAKING*rest)))
	waited = waited+delta if limit < 0.5 else 0.0
	hurry = HURRY_SECONDS if waited > PATIENCE else hurry-delta
	speed = move_toward(speed, limit, (1.4*BRAKING if limit < speed else ACCELERATION)*delta)
	head += speed*delta
	unseen = 0.0 if head < 0.0 or cars.any(func(car): return car.get("is_visible", true)) else unseen+delta
	if (head-length > route.length() or unseen > 10.0) and !has_passenger():
		remove_train()

# Returns the speed that still allows a stop before players, and before the cars and people on tracks in a street
func find_gap() -> float:
	if head < 0.0:
		return INF
	var nose = place_at(head)
	var reach = 0.5*speed*speed/BRAKING+20.0
	var obstacles = get_parent().find_obstacles().map(func(obstacle): return [ obstacle.place, 4.2 ])
	# Someone who can't get away must not stop the train forever
	for user in get_parent().users if hurry <= 0.0 else [ ]:
		obstacles.append([ user.middle(), USER_DISTANCE ])
	obstacles = obstacles.filter(func(obstacle): return obstacle[0].distance_to(nose) < reach)
	for ahead in range(0, ceili(reach), 3) if !obstacles.is_empty() else [ ]:
		if head+ahead > route.length():
			break
		var place = place_at(head+ahead)
		if obstacles.any(func(obstacle): return abs(obstacle[0].y-place.y) < 4.0 and Vector2(obstacle[0].x-place.x, obstacle[0].z-place.z).length() < obstacle[1]):
			return sqrt(2.0*BRAKING*max(0.0, ahead-7.0))
	return INF

# The wheels sound from the car closest to the camera, and the engine and horn from the locomotive in front
func update_sounds():
	var camera = get_viewport().get_camera_3d()
	if route == null or head < 0.0 or camera == null:
		sounds.play_train(0.0, 0.0, false, false)
		return
	var ear = to_local(camera.global_position)
	var nearest = place_at(head)
	for car in cars:
		var place = place_at(head-car.at-0.5*car.size)
		if place.distance_to(ear) < nearest.distance_to(ear):
			nearest = place
	sounds.move_to(nearest, place_at(head-0.5*cars[0].size))
	var is_diesel = kind == "rail"
	var has_horn = is_diesel and route.nodes.any(func(node): return node[0] > head and node[0] < head+HORN_SECONDS*speed)
	sounds.play_train(speed/osm.units_per_meter(int(map.y)), 0.5, is_diesel, has_horn)

# Finds the crossings that any train is close to
func update_crossings(delta):
	var coming = [ ]
	if route != null:
		coming.append_array(find_closing(route, head-length-4.0, head+WARNING*cruising_speed))
	for train in get_tree().get_nodes_in_group(DRIVEN):
		coming.append_array(train.get_closing())
	var warned = { }
	closed_places.clear()
	for entry in coming:
		warned[entry[0]] = closed.get(entry[0], 0.0)+delta
		closed_places.append([ entry[1], entry[2] ])
	if warned.size() != closed.size() or !warned.has_all(closed.keys()):
		is_moving = true
	closed = warned

# Lists the crossings between two places of a route with their position and the direction of the track
static func find_closing(way: Route, from: float, to: float) -> Array:
	return way.nodes.filter(func(node): return node[0] > from and node[0] < to).map(func(node): return [ node[1], way.place_at(node[0]), way.direction_at(node[0]) ])

func get_direction() -> Vector3:
	return route.direction_at(head) if route != null else Vector3.ZERO

func place_at(distance: float) -> Vector3:
	return route.place_at(distance)

func draw_train():
	var counts = { }
	street_places.clear()
	var tiles = get_parent().loaded_tiles() if route != null else [ ]
	var scale_factor = osm.units_per_meter(int(map.y))
	for car in cars:
		# Both ends of a car rest on wheels that follow the track
		var inset = 0.18*car.size
		var front = head-car.at-inset
		var back = head-car.at-car.size+inset
		car.is_visible = false
		if back < 0.0 or front > route.length():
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
		if kind in Railways.PASSENGER_KINDS:
			for step in range(ceili(car.size/PLACE_STEP)+1):
				street_places.append(middle+(step*PLACE_STEP-0.5*car.size)*direction)
	for model in Models.CARS:
		meshes[model].visible_instance_count = counts.get(model, 0)

# Returns the place on the floor at a distance behind the nose, with -Z to the front. People can also stand between two cars
func floor_at(behind: float) -> Transform3D:
	var before = null
	for car in cars:
		if car.get("is_visible", false) and car.model in PASSENGER_CARS:
			if behind < car.at:
				if before == null:
					return car_floor(car, car.at)
				return car_floor(before, before.at+before.size).interpolate_with(car_floor(car, car.at), inverse_lerp(before.at+before.size, car.at, behind))
			if behind <= car.at+car.size:
				return car_floor(car, behind)
			before = car
	return car_floor(before, before.at+before.size) if before != null else Transform3D.IDENTITY

func car_floor(car: Dictionary, behind: float) -> Transform3D:
	var frame = car.place.orthonormalized()
	if car.is_flipped:
		frame = frame.rotated_local(Vector3.UP, PI)
	return frame.translated_local(Vector3(0, Models.INTERIORS[car.model].floor*car.place.basis.get_scale().x, behind-car.at-0.5*car.size))

func draw_doors():
	var counts = { "coach_door": 0, "tram_door": 0, "end_door": 0 }
	var riding = cars.filter(func(car): return car.model in PASSENGER_CARS)
	for car in riding:
		if !car.get("is_visible", false):
			continue
		for door in Models.INTERIORS[car.model].doors:
			for side in [ -1, 1 ]:
				for leaf in [ -1, 1 ]:
					add_door(counts, car.model+"_door", car, Models.door_place(car.model, door, side, leaf, door_opening))
		if car.model == "coach":
			for end in [ -1, 1 ]:
				if is_same(car, riding[0 if end < 0 else -1]):
					add_door(counts, "end_door", car, Transform3D(Basis.IDENTITY, Vector3(0, 0, end*(0.5*Models.CARS.coach[0]-0.04))))
	for model in counts:
		meshes[model].visible_instance_count = counts[model]

func add_door(counts: Dictionary, model: String, car: Dictionary, place: Transform3D):
	var index = counts[model]
	if index < meshes[model].instance_count:
		meshes[model].set_instance_transform(index, car.place*place)
		meshes[model].set_instance_custom_data(index, car.custom)
		counts[model] = index+1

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
