extends Node3D

# Lets a train pass every now and then, and closes the crossings in time. traffic.gd adds this and asks is_closed for its cars

const Route = preload("res://addons/openstreetmap/train_route.gd")
const Models = preload("res://addons/openstreetmap/train_models.gd")
const Sounds = preload("res://addons/openstreetmap/train_sounds.gd")
const Railways = preload("res://addons/openstreetmap/railways.gd")
const Text = preload("res://addons/openstreetmap/letters.gd")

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
# Trains get their route this many seconds ahead, and the boards at stations show them
const PLAN_SECONDS = 90.0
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
const MAX_STAIRS = 160
# Doors get stairs when the platform lies this much lower, and nobody gets out above a deeper drop, in meters
const MIN_STAIRS = 0.3
const MAX_DROP = 2.6
const DROP_SECONDS = 0.5
# Seconds that doors take to open, and how long before the departure they start to close
const DOOR_SECONDS = 1.2
const CLOSING_SECONDS = 2.0
# Road users closer than this to the middle of the track are in the way
const USER_DISTANCE = 2.9
# The same for players on foot, in meters
const PERSON_SPACE = 1.6
# After this many seconds a train ignores the road users in its way for a while
const PATIENCE = 14.0
# After this many seconds behind another train or anything else that stays, trains back away, and those with a player on board open their doors
const HOLD_SECONDS = 20.0
const BACKING_SPEED = 0.5
# Free track that stays between two trains
const GAP = 12.0
# Dispatchers look this far ahead for oncoming trains and choose another track in time
const DISPATCH = 700.0
# Trains that backed away go on once this much track is free
const FREE_TRACK = 200.0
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
# Stops on another track don't count, in meters
const STOP_REACH = 7.0
# Platforms begin closer to the middle of the track than this, in meters
const PLATFORM_DISTANCE = 2.6
# People at a station get the next train there when they're closer than this
const WAITING_DISTANCE = 220.0
const WAITING_SECONDS = 40.0
# Trains begin their way this far before a station where the player waits
const APPROACH = 900.0
const STATION_SPACING = 130.0
# Trains stop up to this far from the mapped place to stand at the middle of the platform
const MAX_SHIFT = 300.0
# Stops this close to the middle of a track belong to it, in meters
const OWN_TRACK = 1.0
const PLATFORM_STEP = 10.0
# Platforms within this distance belong to a station
const PLATFORM_REACH = 80.0
# Trains turn back after the last station when the track ends within this distance
const TURN_DISTANCE = 250.0
# Tracks are longer than the straight line to a station by about this factor
const DETOUR = 1.1
const SCHEDULED = "scheduled_trains"
const WHITE = 0.0
# These are for players at the controls, in meters and seconds
const DRIVER_SPEED = 27.0
const TRAM_SPEED = 20.0
const BACK_SPEED = 8.0
const DRIVER_ACCELERATION = 1.6
const DRIVER_BRAKING = 3.5
const ROLLING_BRAKE = 0.15
# Players see this much track ahead of the train and behind it, in scene units
const DRIVER_VIEW = 900.0
# Trains with a player count as stopping at a station up to this far from the best place, in scene units
const STOP_ROOM = 90.0

var route : Route = null
# Stations ahead with their name, the place of the nose where the train stops and the sides of their platforms, and the place of the last one
var stops = [ ]
var last_stop = -INF
# Where the last station is on the map, because trains may stop a bit before or behind it
var last_mark = -INF
# The place where the player waits for this train
var awaited = null
# Tells that the track ends ahead, and that loading more of the map won't change it
var is_ending = false
# Seconds that it still stands at a station
var dwell = 0.0
var station_name = ""
var last_track = ""
# Doors on the left are -1 and those on the right 1
var open_sides = [ ]
# How far the doors are open from 0 to 1
var door_opening = 0.0
# How far the ground lies below the open doors in units, by their distance behind the nose and their side. Doors above no floor are missing
var drops = { }
var drop_wait = 0.0
# The player on board of this train, who needs is_driven
var seat = null
# The player at the controls, who needs is_driven, throttle and is_blowing
var driver = null
# Braking ends when the train stands, and going back needs the key again
var has_braked = false
var kind = ""
# Models from the front to the back, with their distance behind the nose and their colors
var cars = [ ]
var bodies = [ ]
var length = 0.0
var head = 0.0
var speed = 0.0
var cruising_speed = 0.0
# Seconds until the next train leaves, and until another try to find a route for it
var pause = 0.0
var retry = 0.0
var unseen = 0.0
# OSM nodes on tracks where a train comes, with the seconds since the first blink
var closed = { }
# Where those nodes are, each with the direction of the track
var closed_places = [ ]
# Cars in the same street brake for these places along all trains, each with the direction and speed of the train
var street_places = [ ]
# Places of the trains that players use or left behind, and how fast this train may go before them
var others = { }
var train_limit = INF
# Seconds that the way has been blocked, and what the train does about it
var held_seconds = 0.0
var is_held = false
var is_backing = false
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
	meshes.stair = add_mesh(Models.stair(material), MAX_STAIRS)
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
	if route != null and Engine.get_process_frames()%60 == 0 and head < -WARNING*cruising_speed:
		check_plan()
	if route == null:
		pause = max(pause-delta, 0.0)
		retry -= delta
		if pause < PLAN_SECONDS and retry < 0.0 and !map.is_center_missing():
			retry = 5.0
			start_train(pause)
	else:
		move_train(delta)
	door_opening = move_toward(door_opening, 1.0 if dwell > CLOSING_SECONDS or is_held else 0.0, delta/DOOR_SECONDS)
	draw_train()
	draw_doors()
	find_drops(delta)
	draw_stairs()
	update_sounds()
	update_crossings(delta)
	update_equipment(delta)

# Trains that didn't leave yet get another route when the player went somewhere else or another train takes the track, and arrive at the same time
func check_plan():
	var station = find_waiting_place()
	var start = Vector2(route.points[0].x, route.points[0].z)
	if (station != null and !stops.any(func(stop): return is_stop_near(stop, station.position, station.name))) or !get_parent().loaded_tiles().any(func(tile): return Rect2(tile.position.x, tile.position.z, osm.TILE_SIZE, osm.TILE_SIZE).grow(1.0).has_point(start)) or route.find_train(0.0, route.length(), find_planned(), osm.units_per_meter(int(map.y)), true) < INF:
		var rest = -head/cruising_speed-WARNING
		remove_train()
		pause = rest
		retry = 0.0

# Returns the place and name of the closest stop to the player, or null when none is near
func find_waiting_place():
	var center = Vector3(map.center.x, 0, map.center.y)
	var best = null
	for tile in get_parent().loaded_tiles():
		for stop in tile.data.road_network.get("stops", [ ]):
			var place = tile.position+Vector3(stop.position.x, 0, stop.position.y)
			if place.distance_to(center) < (WAITING_DISTANCE if best == null else best.position.distance_to(center)):
				best = { position = place, name = stop.name }
	return best

# Takes the seconds until the train leaves its hidden start
func start_train(rest: float):
	var tiles = get_parent().loaded_tiles().filter(func(tile): return tile.data.railways.rails.any(is_used))
	if tiles.is_empty():
		return
	var center = Vector3(map.center.x, 0, map.center.y)
	var station = find_waiting_place()
	if station != null:
		rest = min(rest, WAITING_SECONDS)
	var planned = find_planned()
	var scale_factor = osm.units_per_meter(int(map.y))
	for attempt in range(10):
		var tile = tiles[random.randi()%tiles.size()]
		var rails = tile.data.railways.rails.filter(is_used)
		if station != null and attempt < 6:
			# Serves the station where the player is first
			var near = [ ]
			for other in tiles:
				near.append_array(other.data.railways.rails.filter(func(track): return is_used(track) and Array(track.points).any(func(p): return Vector2(p.x+other.position.x-station.position.x, p.z+other.position.z-station.position.z).length() < 0.5*STATION_REACH)).map(func(track): return [ other, track ]))
			var served = near.filter(func(choice): return has_platform(choice[1], choice[0].position, station.position))
			if !served.is_empty():
				near = served
			if !near.is_empty():
				var choice = near[random.randi()%near.size()]
				tile = choice[0]
				rails = [ choice[1] ]
		var rail = rails[random.randi()%rails.size()]
		var option = Route.new()
		option.add(rail, tile.position, random.randf() < 0.5)
		for end in range(2):
			extend_route(option, MAX_ROUTE)
			option.reverse()
		if option.find_train(0.0, option.length(), planned, scale_factor) < INF and !option.take_detour(get_parent().loaded_tiles(), 0.0, option.length(), option.length(), planned, scale_factor, is_used):
			continue
		var is_awaited = station != null and attempt < 6
		# People at a station want to get somewhere
		if is_awaited and attempt < 4 and range(2).all(func(_i): option.reverse(); return is_dead_end(option)):
			continue
		var is_hidden = func(p): return Vector2(p.x-center.x, p.z-center.z).length() > HIDDEN_DISTANCE
		if !is_hidden.call(option.points[0]):
			option.reverse()
		# Players may see where the track ends when the train turns back there
		if option.length() > MIN_ROUTE and is_hidden.call(option.points[0]) and (is_hidden.call(option.points[-1]) or (is_awaited and is_dead_end(option))):
			route = option
			kind = rail.kind
			awaited = station.position if is_awaited else null
			if is_awaited:
				shorten_way(station.position)
			make_train(rail, is_awaited)
			head -= rest*cruising_speed
			find_stops()
			return

# Freight yards and sidings are for the players
static func is_used(rail: Dictionary) -> bool:
	return rail.is_main

# Players at a station always get a train that stops
func make_train(rail, is_awaited: bool):
	var scale_factor = osm.units_per_meter(int(map.y))
	cruising_speed = rail.speed*scale_factor
	speed = cruising_speed
	cars = [ ]
	length = 0.0
	unseen = 0.0
	var tint = [ 4, 5, 6, 1, 8 ][random.randi()%5]
	for model in Models.compose(rail.kind, random, is_awaited, near_stops(route.points).size() > 0):
		var size = Models.CARS[model][0]*scale_factor
		var colors = [ 0, 4, 5, 13, 3, 6, 8, 2 ]
		cars.append({ model = model, at = length, size = size, is_flipped = Models.CARS[model][3] and !cars.is_empty(), custom = Color(0, tint if Models.CARS[model][4] else colors[random.randi()%colors.size()], -1, 0) })
		length += size+Models.COUPLING*scale_factor
	# The crossings at the start close in time as well
	head = -cruising_speed*WARNING
	stops = [ ]
	last_stop = -INF
	last_mark = -INF
	dwell = 0.0
	train_limit = INF
	held_seconds = 0.0
	is_held = false
	is_backing = false
	station_name = ""

func remove_train():
	route = null
	street_places.clear()
	for body in bodies:
		body.queue_free()
	bodies.clear()
	cars = [ ]
	pause = random.randf_range(pause_min, pause_max)*(1.0 if kind == "rail" else passenger_factor)

# Tells whether a player is on board, also at the controls
func has_passenger() -> bool:
	return has_driver() or (is_instance_valid(seat) and seat.is_driven)

func has_driver() -> bool:
	return is_instance_valid(driver) and driver.is_driven

func carries_people() -> bool:
	return cars.any(func(car): return car.model in PASSENGER_CARS)

# Tells whether the doors are open
func is_boarding() -> bool:
	return route != null and (dwell > 0.0 or is_held) and carries_people()

# Lists the stations along some points with their name and their distance
func near_stops(points: PackedVector3Array) -> Array:
	var found = [ ]
	var scale_factor = osm.units_per_meter(int(map.y))
	for tile in get_parent().loaded_tiles():
		for stop in tile.data.road_network.get("stops", [ ]):
			var place = Vector2(tile.position.x, tile.position.z)+stop.position
			var best = STOP_REACH*scale_factor if stop.is_on_track else STATION_REACH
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
				found.append({ at = at, name = stop.name, rank = 2 if !stop.is_on_track else int(best > OWN_TRACK*scale_factor) })
	# Stops on the track itself know their place best, before those of the other direction and stations beside it
	found.sort_custom(func(a, b): return a.rank < b.rank if a.rank != b.rank else a.at < b.at)
	return found

# The middle of the train stops at the station
func find_stops():
	if !carries_people():
		return
	is_ending = is_dead_end(route)
	for station in near_stops(route.points):
		var mark = station.at+0.5*length
		var is_new = !stops.any(func(stop): return abs(stop.mark-mark) < (4.0 if stop.name == station.name and stop.name != "" else 1.0)*STATION_SPACING) and abs(last_mark-mark) > STATION_SPACING
		if !is_new or (mark > route.length() and !is_ending):
			continue
		var nose = min(mark+find_shift(station.at), route.length()-6.0)
		if nose > max(head+20.0, length) and is_served(nose-0.5*length):
			stops.append({ nose = nose, mark = mark, name = station.name, track = find_track(nose-0.5*length), sides = find_sides(nose-0.5*length) })
	stops.sort_custom(func(a, b): return a.nose < b.nose)

# Returns how far the train goes on or stays behind a place to stand at the middle of the platform. Long platforms often have their stops at an end
func find_shift(at: float) -> float:
	var reach = MAX_SHIFT+0.5*length
	var count = ceili(2.0*reach/PLATFORM_STEP)
	var found = range(count+1).map(func(i): return !find_platforms(at-reach+i*PLATFORM_STEP).is_empty())
	var best = 0.0
	var nearest = INF
	var from = 0
	for i in range(1, count+2):
		if i <= count and found[i] == found[from]:
			continue
		# Other stations along the track have platforms too, and the closest one counts
		if found[from]:
			var ends = [ from*PLATFORM_STEP-reach, (i-1)*PLATFORM_STEP-reach ]
			var distance = max(ends[0], -ends[1], 0.0)
			if distance < nearest:
				nearest = distance
				best = 0.5*(ends[0]+ends[1])
		from = i
	return clamp(best, -MAX_SHIFT, MAX_SHIFT)

# Returns the number of the track at a place, or that of its platform, or an empty text
func find_track(at: float) -> String:
	var place = place_at(at)
	var numbers = { }
	for tile in get_parent().loaded_tiles():
		var local = place-tile.position
		for rail in tile.data.railways.rails:
			if rail.get("number", "") != "" and route.visited.has(rail.id) and range(1, rail.points.size()).any(func(i): return Geometry3D.get_closest_point_to_segment(local, rail.points[i-1], rail.points[i]).distance_to(local) < 1.0):
				return rail.number
		var ahead = direction_at(at)
		for side in [ -1, 1 ]:
			var p = Vector2(local.x, local.z)+side*PLATFORM_DISTANCE*osm.units_per_meter(int(map.y))*Vector2(-ahead.z, ahead.x)
			for slab in tile.data.road_network.platforms.slabs:
				if slab.get("number", "") != "" and Geometry2D.is_point_in_polygon(p, slab.points):
					numbers[slab.number] = true
	# Platforms between two tracks have both numbers
	return numbers.keys()[0] if numbers.size() == 1 and !numbers.keys()[0].contains(";") else ""

# Tells whether the track ends inside the loaded map, where nothing can follow
func is_dead_end(option: Route) -> bool:
	var ahead = (option.points[-1]-option.points[-2]).normalized()
	var tiles = get_parent().loaded_tiles()
	var is_loaded = [ 0.0, 15.0 ].all(func(distance): return tiles.any(func(tile): return Rect2(tile.position.x, tile.position.z, osm.TILE_SIZE, osm.TILE_SIZE).has_point(Vector2(option.points[-1].x, option.points[-1].z)+distance*Vector2(ahead.x, ahead.z))))
	return is_loaded and Route.find_next(tiles, option.points[-1], ahead).filter(func(next): return (is_used(next.rail) or next.rail.is_link) and !option.visited.has(next.rail.id)).is_empty()

# The back of the train becomes its front, and people on board stay where they are
func turn_back():
	move_start(route.restore_start())
	var whole = route.length()
	route.reverse()
	var end = length-Models.COUPLING*osm.units_per_meter(int(map.y))
	# The last station is next again, unless the train still stands there
	last_mark = whole-last_mark+length if abs(head-last_stop) < 3.0 else -INF
	last_stop = whole-last_stop+length if last_stop > 0.0 else -INF
	head = whole-head+end
	for car in cars:
		car.at = end-car.at-car.size
		car.is_flipped = !car.is_flipped
	cars.reverse()
	drops.clear()
	open_sides = open_sides.map(func(side): return -side)
	if is_instance_valid(seat) and seat.is_driven:
		seat.turn_around(end)
	stops = [ ]
	extend_route(route, route.length()+osm.TILE_SIZE)
	find_stops()

# Call this when the route got longer at its start
func move_start(added: float):
	head += added
	last_stop += added
	last_mark += added
	for stop in stops:
		stop.nose += added
		stop.mark += added

# Lets a train start closer to the station where people wait, and still out of sight
func shorten_way(station: Vector3):
	var best = INF
	var at = 0.0
	for i in range(route.points.size()):
		var distance = Vector2(route.points[i].x-station.x, route.points[i].z-station.z).length()
		if distance < best:
			best = distance
			at = route.lengths[i]
	route.trim_start(at-APPROACH)

# Lists the sides of the track with a platform, where 1 is on the right, and both when there's none
func find_sides(at: float) -> Array:
	var sides = range(-3, 4).map(func(step): return find_platforms(at+6.0*step))
	var result = [ -1, 1 ].filter(func(side): return sides.any(func(found): return side in found))
	return result if !result.is_empty() else [ -1, 1 ]

# Fast trains pass stations where only other tracks have a platform
func is_served(at: float) -> bool:
	var place = place_at(at)
	if range(-3, 4).any(func(step): return !find_platforms(at+6.0*step).is_empty()) or (awaited != null and Vector2(place.x-awaited.x, place.z-awaited.z).length() < STATION_SPACING):
		return true
	return find_slabs(place).is_empty()

# Lists the outlines of the platforms around a place
func find_slabs(place: Vector3) -> Array:
	var result = [ ]
	for tile in get_parent().loaded_tiles():
		var local = Vector2(place.x-tile.position.x, place.z-tile.position.z)
		for slab in tile.data.road_network.platforms.slabs:
			if Array(slab.points).any(func(p): return p.distance_to(local) < PLATFORM_REACH):
				result.append(Transform2D(0.0, Vector2(tile.position.x, tile.position.z))*slab.points)
	return result

# Tells whether people reach a track from a platform close to a place
func has_platform(rail: Dictionary, origin: Vector3, place: Vector3) -> bool:
	var slabs = find_slabs(place)
	var space = PLATFORM_DISTANCE*osm.units_per_meter(int(map.y))
	for i in range(rail.points.size()-1) if !slabs.is_empty() else [ ]:
		var from = Vector2(rail.points[i].x+origin.x, rail.points[i].z+origin.z)
		var to = Vector2(rail.points[i+1].x+origin.x, rail.points[i+1].z+origin.z)
		if Geometry2D.get_closest_point_to_segment(Vector2(place.x, place.z), from, to).distance_to(Vector2(place.x, place.z)) > PLATFORM_REACH:
			continue
		for step in range(ceili(from.distance_to(to)/PLATFORM_STEP)+1):
			var p = from.move_toward(to, step*PLATFORM_STEP)
			for side in [ -space, space ]:
				if slabs.any(func(slab): return Geometry2D.is_point_in_polygon(p+side*(to-from).normalized().orthogonal(), slab)):
					return true
	return false

func find_platforms(at: float) -> Array:
	if at < 0.0 or at > route.length():
		return [ ]
	var ahead = direction_at(at)
	var across = PLATFORM_DISTANCE*osm.units_per_meter(int(map.y))*Vector3(-ahead.z, 0, ahead.x)
	return [ -1, 1 ].filter(func(side): return is_on_platform(Vector2(place_at(at).x+side*across.x, place_at(at).z+side*across.z)))

func is_on_platform(p: Vector2) -> bool:
	return get_parent().loaded_tiles().any(func(tile): return tile.data.road_network.platforms.slabs.any(func(slab): return Geometry2D.is_point_in_polygon(p-Vector2(tile.position.x, tile.position.z), slab.points)))

func direction_at(distance: float) -> Vector3:
	return route.direction_at(distance)

# Returns when the train stops near a place and where it goes from there, or nothing when it doesn't. Boards at stations show this
func find_arrival(place: Vector3, station: String = "") -> Dictionary:
	if route == null or !carries_people():
		return { }
	var seconds = max(dwell, 0.0)
	var from = head
	if dwell > 0.0 and is_stop_near({ nose = last_stop, name = station_name }, place, station):
		return { seconds = 0.0, is_here = true, to = get_destination(), track = last_track, toward = find_toward(place, last_stop) }
	for stop in stops:
		seconds += get_travel_seconds(stop.nose-from)
		if is_stop_near(stop, place, station):
			return { seconds = seconds, is_here = false, to = get_destination() if !is_same(stop, stops[-1]) or !find_next_station().is_empty() else "", track = stop.track, toward = find_toward(place, stop.nose) }
		seconds += STATION_SECONDS
		from = stop.nose
	return { }

# Returns the direction from a board to the track beside it
func find_toward(place: Vector3, nose: float) -> Vector3:
	var closest = INF
	var result = Vector3.ZERO
	for i in range(ceili(length/PLATFORM_STEP)+1):
		var way = (place_at(nose-i*PLATFORM_STEP)-place)*Vector3(1, 0, 1)
		if way.length() < closest:
			closest = way.length()
			result = way
	return result

# Platforms can be long, and all stops with the name of a station belong to it
func is_stop_near(stop: Dictionary, place: Vector3, station: String) -> bool:
	var middle = place_at(stop.nose-0.5*length)
	return Vector2(place.x-middle.x, place.z-middle.z).length() < (3.0 if station != "" and stop.name == station else 0.5)*STATION_SPACING

func get_travel_seconds(distance: float) -> float:
	return distance/cruising_speed+0.5*cruising_speed/STATION_BRAKING+(0.5*cruising_speed/ACCELERATION if speed < 0.5*cruising_speed else 0.0)

# The last station that's known so far
func get_destination() -> String:
	var next = find_next_station()
	return next.name if !next.is_empty() else stops[-1].name if !stops.is_empty() else ""

# Returns the station after the end of the loaded map with its distance from the nose, or nothing when it isn't known
func find_next_station() -> Dictionary:
	if is_ending or !carries_people() or route == null or route.beyond[0].is_empty():
		return { }
	var station = route.beyond[0]
	var corner = map.reference_position.floor()
	var place = osm.pos_in_tile(station[0], station[1], int(corner.x), int(corner.y))-(map.reference_position-corner)*osm.TILE_SIZE
	var end = route.points[-1]
	var rest = place-Vector2(end.x, end.z)
	var ahead = end-route.points[-2]
	if rest.dot(Vector2(ahead.x, ahead.z)) < 0.0 or station[2] == station_name or stops.any(func(stop): return stop.name == station[2]):
		return { }
	return { name = station[2], distance = route.length()-head+DETOUR*rest.length() }

static func get_time_text(seconds: float) -> String:
	return "%d s" % (5*ceili(0.2*seconds)) if seconds < 95.0 else "%d min" % roundi(seconds/60.0)

# Returns two lines about the next station for people on board
func get_notice() -> Array:
	if is_held:
		return [ "The track ahead is blocked", "Doors are open" ]
	if held_seconds > 3.0:
		return [ "The track ahead is blocked", "Waiting" ]
	if dwell > 0.0:
		return [ Text.readable(station_name) if station_name != "" else "Station", "Doors close in %d s" % ceili(dwell-CLOSING_SECONDS) if dwell > CLOSING_SECONDS else "Doors close" ]
	if stops.is_empty():
		var next = find_next_station()
		return [ "Next stop  "+Text.readable(next.name), get_time_text(get_travel_seconds(next.distance)) ] if !next.is_empty() else [ ]
	var rest = stops[0].nose-head
	return [ "Next stop  "+Text.readable(stops[0].name) if stops[0].name != "" else "Next stop", "Arriving" if rest < 60.0 else get_time_text(get_travel_seconds(rest)) ]

# Goes on over tracks that the route doesn't have yet
func extend_route(option: Route, wanted_length: float):
	option.extend(get_parent().loaded_tiles(), wanted_length, func(rail): return is_used(rail) and !option.visited.has(rail.id), func(rail): return rail.is_link and !option.visited.has(rail.id))

# Lists where this train is, and the track that it needs to stop, for the other trains
func get_places() -> Array:
	if route == null or head < 0.0:
		return [ ]
	var braking = 0.5*speed*speed/BRAKING
	return route.list_places(head-length-(braking if speed < 0.0 else 0.0), head+(braking if speed > 0.0 else 0.0), speed)

func find_planned() -> Dictionary:
	var places = [ ]
	for train in get_tree().get_nodes_in_group(DRIVEN):
		places.append_array(train.get_planned())
	return Route.make_grid(places, osm.units_per_meter(int(map.y)))

# Finds out how fast the train may go before others, and changes to a free track when one comes towards it
func watch_trains():
	var scale_factor = osm.units_per_meter(int(map.y))
	var places = [ ]
	for train in get_tree().get_nodes_in_group(DRIVEN):
		places.append_array(train.get_places())
	others = Route.make_grid(places, scale_factor)
	var reach = 0.5*speed*speed/BRAKING+GAP+20.0
	var end = head-length if is_backing else head
	var at = route.find_train(end, end+(-reach if is_backing else reach), others, scale_factor)
	train_limit = sqrt(2.0*BRAKING*max(0.0, abs(at-end)-GAP)) if at != INF else INF

func dispatch():
	var scale_factor = osm.units_per_meter(int(map.y))
	var planned = find_planned()
	if is_backing or route.find_train(head, head+DISPATCH, planned, scale_factor, true) == INF:
		return
	# Switches right in front of the train are too close
	var after = head+0.5*speed*speed/BRAKING+5.0
	if route.take_detour(get_parent().loaded_tiles(), after, DISPATCH, route.length(), planned, scale_factor, is_used):
		stops = stops.filter(func(stop): return stop.nose < after)
		find_stops()

# Trains that wait for too long go back, and people on board may leave them
func update_hold(delta, limit: float):
	held_seconds = held_seconds+delta if limit < 0.5 and speed < 0.5 and !is_backing else 0.0
	if is_held and limit > 2.0:
		is_held = false
		dwell = CLOSING_SECONDS
	elif is_backing and route.find_train(head, head+FREE_TRACK, others, osm.units_per_meter(int(map.y))) == INF and find_gap() == INF:
		is_backing = false
	elif held_seconds > HOLD_SECONDS and head > 0.0:
		if !has_passenger():
			is_backing = true
			is_held = false
		elif !is_held:
			is_held = true
			open_sides = find_sides(head-0.5*length)

func move_train(delta):
	if head > 0.0 and Engine.get_process_frames()%6 == 0:
		watch_trains()
	if has_driver():
		drive_train(delta)
		return
	if head > 0.0 and Engine.get_process_frames()%60 == 30:
		dispatch()
	# Tiles that load meanwhile make the route longer
	if head > route.length()-300.0 and Engine.get_process_frames()%30 == 0:
		extend_route(route, route.length()+osm.TILE_SIZE)
		find_stops()
	if dwell > 0.0:
		dwell -= delta
		speed = 0.0
		return
	if is_ending and speed < 0.5 and stops.is_empty() and carries_people() and !is_backing and route.length()-head < (TURN_DISTANCE if abs(head-last_stop) < 3.0 else 8.0):
		turn_back()
		return
	var limit = min(cruising_speed, find_gap(), train_limit)
	update_hold(delta, limit)
	if is_backing:
		var tail = place_at(head-length-4.0)
		var is_free = !get_parent().find_obstacles().any(func(obstacle): return !obstacle.is_train and obstacle.place.distance_to(tail) < 9.0)
		speed = max(-min(BACKING_SPEED*cruising_speed, train_limit), speed-ACCELERATION*delta) if is_free else 0.0
		head += speed*delta
		unseen = 0.0 if cars.any(func(car): return car.get("is_visible", true)) else unseen+delta
		if head < 0.0 or unseen > 10.0:
			remove_train()
		return
	if has_passenger() or (is_ending and carries_people()):
		# Waits for more track instead of leaving the map with somebody on board
		limit = min(limit, sqrt(2.0*STATION_BRAKING*max(0.0, route.length()-head-5.0)))
	if !stops.is_empty():
		var rest = stops[0].nose-head
		if rest < 1.0:
			var stop = stops.pop_front()
			last_stop = stop.nose
			last_mark = stop.mark
			station_name = stop.name
			last_track = stop.track
			open_sides = stop.sides
			dwell = STATION_SECONDS
		else:
			limit = min(limit, max(1.5, sqrt(2.0*STATION_BRAKING*rest)))
	waited = waited+delta if limit < 0.5 else 0.0
	hurry = HURRY_SECONDS if waited > PATIENCE else hurry-delta
	speed = min(move_toward(speed, limit, (1.4*BRAKING if limit < speed else ACCELERATION)*delta), train_limit)
	head += speed*delta
	unseen = 0.0 if head < 0.0 or cars.any(func(car): return car.get("is_visible", true)) else unseen+delta
	if (head-length > route.length() or unseen > 10.0) and !has_passenger():
		remove_train()

# Moves the train as the player at the controls wants. It only stops by itself before other trains and where the track ends
func drive_train(delta):
	var scale_factor = osm.units_per_meter(int(map.y))
	var throttle = driver.throttle
	if Engine.get_process_frames()%20 == 0:
		var old = route.length()
		move_start(route.look_ahead(get_parent().loaded_tiles(), head-length, head, DRIVER_VIEW))
		if route.length() != old:
			find_stops()
	held_seconds = 0.0
	is_held = false
	unseen = 0.0
	has_braked = has_braked and throttle != 0.0
	if speed == 0.0:
		if throttle == 0.0 or has_braked:
			wait_at_platform()
			return
		# The doors have to close first
		dwell = 0.0
		if door_opening > 0.0:
			return
	is_backing = speed < 0.0 or (speed == 0.0 and throttle < 0.0)
	var units = scale_factor*delta
	if throttle == 0.0:
		speed = move_toward(speed, 0.0, ROLLING_BRAKE*units)
	elif throttle*speed < 0.0:
		speed = move_toward(speed, 0.0, DRIVER_BRAKING*abs(throttle)*units)
		has_braked = speed == 0.0
	else:
		var fastest = DRIVER_SPEED if kind == "rail" else TRAM_SPEED
		speed = move_toward(speed, (fastest if throttle > 0.0 else -BACK_SPEED)*scale_factor, DRIVER_ACCELERATION*abs(throttle)*units)
	var rooms = [ head-length-2.0, route.length()-head-5.0 ].map(func(room): return min(train_limit, sqrt(2.0*DRIVER_BRAKING*scale_factor*max(room, 0.0))))
	speed = clamp(speed, -rooms[0], rooms[1])
	head += speed*delta
	stops = stops.filter(func(stop): return stop.nose > head-STOP_ROOM)

# Opens the doors of a train that a player stopped, when it has a platform beside it
func wait_at_platform():
	if dwell > 0.0:
		dwell = STATION_SECONDS
		return
	if !carries_people() or range(0, ceili(length), int(PLATFORM_STEP)).all(func(behind): return find_platforms(head-behind).is_empty()):
		return
	var near = stops.filter(func(stop): return abs(stop.nose-head) < STOP_ROOM)
	if !near.is_empty():
		last_mark = near[0].mark
		station_name = near[0].name
		last_track = near[0].track
		stops.erase(near[0])
	elif abs(last_stop-head) > STATION_SPACING+0.5*length:
		station_name = ""
		last_track = ""
	last_stop = head
	open_sides = find_sides(head-0.5*length)
	dwell = STATION_SECONDS

# Takes the leftmost or rightmost track at the next switch for the player at the controls, and side is 1 for left
func choose_track(side: int):
	move_start(route.choose_track(get_parent().loaded_tiles(), head-length, head, speed < 0.0, side, DRIVER_VIEW))
	stops.clear()
	find_stops()

# The player left the controls. A train that stands waits as long as at a station before it goes on
func drive_alone():
	if route == null:
		return
	is_backing = false
	has_braked = false
	if abs(speed) < 1.0:
		speed = 0.0
		if dwell <= 0.0:
			open_sides = [ ]
			station_name = ""
		dwell = STATION_SECONDS
	stops.clear()
	find_stops()

# Returns two lines for the player at the controls
func get_driver_notice() -> Array:
	if train_limit < 1.0:
		return [ "Another train is ahead", "Wait or go back" ]
	if dwell > 0.0:
		return [ Text.readable(station_name) if station_name != "" else "Station", "Doors are open" ]
	var next = { name = stops[0].name, distance = stops[0].nose-head } if !stops.is_empty() else find_next_station()
	if next.is_empty():
		return [ ]
	var meters = next.distance/osm.units_per_meter(int(map.y))
	return [ "Next stop  "+Text.readable(next.name) if next.name != "" else "Next stop", "Stop here" if meters < 25.0 else "%d m" % (10*roundi(0.1*meters)) if meters < 1000.0 else "%.1f km" % (0.001*meters) ]

# Returns the speed that still allows a stop before players, and before the cars and people on tracks in a street
func find_gap() -> float:
	if head < 0.0:
		return INF
	var nose = place_at(head)
	var reach = 0.5*speed*speed/BRAKING+20.0
	# People on a platform stand right beside the train
	var person_distance = PERSON_SPACE*osm.units_per_meter(int(map.y))
	var obstacles = get_parent().find_obstacles().filter(func(obstacle): return !obstacle.is_train).map(func(obstacle): return [ obstacle.place, person_distance if obstacle.size.x < 1.0 else 4.2 ])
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
	var engines = cars.filter(func(car): return car.model == "locomotive")
	var engine = engines[0] if !engines.is_empty() else cars[0]
	sounds.move_to(nearest, place_at(head-engine.at-0.5*engine.size))
	var is_diesel = kind == "rail"
	var has_horn = is_diesel and route.nodes.any(func(node): return node[0] > head and node[0] < head+HORN_SECONDS*speed)
	if has_driver():
		sounds.play_train(speed/osm.units_per_meter(int(map.y)), abs(driver.throttle), is_diesel, driver.is_blowing)
		return
	sounds.play_train(speed/osm.units_per_meter(int(map.y)), 0.5, is_diesel, has_horn)

# Finds the crossings that any train is close to
func update_crossings(delta):
	var coming = [ ]
	if route != null:
		coming.append_array(find_closing(route, head-length-4.0+min(speed, 0.0)*WARNING, head+(0.0 if is_backing else WARNING*max(speed, 0.0)+4.0 if has_driver() else WARNING*cruising_speed)))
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
	for train in get_tree().get_nodes_in_group(DRIVEN):
		if train.is_driven or train.speed != 0.0:
			street_places.append_array(train.route.list_places(train.head-train.length, train.head, train.speed))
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
				street_places.append([ middle+(step*PLACE_STEP-0.5*car.size)*direction, speed*get_direction() ])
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
					add_door(counts, car.model+"_door", car, Models.door_place(car.model, door, side, leaf, door_opening if (-side if car.is_flipped else side) in open_sides else 0.0))
		if car.model == "coach":
			for end in [ -1, 1 ]:
				if is_same(car, riding[0 if (end < 0) != car.is_flipped else -1]):
					add_door(counts, "end_door", car, Transform3D(Basis.IDENTITY, Vector3(0, 0, end*(0.5*Models.CARS.coach[0]-0.04))))
	for model in counts:
		meshes[model].visible_instance_count = counts[model]

func add_door(counts: Dictionary, model: String, car: Dictionary, place: Transform3D):
	var index = counts[model]
	if index < meshes[model].instance_count:
		meshes[model].set_instance_transform(index, car.place*place)
		meshes[model].set_instance_custom_data(index, car.custom)
		counts[model] = index+1

static func drop_key(behind: float, side: int) -> Vector2i:
	return Vector2i(roundi(10.0*behind), side)

# Lists the doors of a car as distances behind the nose of the train
func list_doors(car: Dictionary) -> Array:
	var scale_factor = osm.units_per_meter(int(map.y))
	return Models.INTERIORS[car.model].doors.map(func(door): return car.at+0.5*car.size+(-door if car.is_flipped else door)*scale_factor)

# Looks for the floor outside of the open doors, which may load after the train arrived
func find_drops(delta):
	if door_opening <= 0.0:
		drops.clear()
		drop_wait = 0.0
		return
	drop_wait -= delta
	if drop_wait > 0.0:
		return
	drop_wait = DROP_SECONDS
	var scale_factor = osm.units_per_meter(int(map.y))
	var space = get_world_3d().direct_space_state
	for car in cars:
		if !(car.model in PASSENGER_CARS) or !car.get("is_visible", false):
			continue
		for door in list_doors(car):
			for side in open_sides:
				if drops.has(drop_key(door, side)):
					continue
				var frame = global_transform*floor_at(door)
				var edge = 0.5*Models.CARS[car.model][1]
				var ray = PhysicsRayQueryParameters3D.create(frame*(scale_factor*Vector3(side*(edge+0.9), 0.6, 0)), frame*(scale_factor*Vector3(side*(edge+0.9), -MAX_DROP, 0)), 3)
				ray.exclude = get_tree().get_nodes_in_group("people").filter(func(person): return person is CollisionObject3D).map(func(person): return person.get_rid())
				var hit = space.intersect_ray(ray)
				if !hit.is_empty():
					drops[drop_key(door, side)] = -(frame.affine_inverse()*hit.position).y

# Returns how many steps lead down from a door
static func count_stairs(drop: float, scale_factor: float) -> int:
	return ceili(drop/scale_factor/Models.STAIR_RISE)-1 if drop > MIN_STAIRS*scale_factor else 0

func draw_stairs():
	var scale_factor = osm.units_per_meter(int(map.y))
	var index = 0
	for key in drops:
		var count = count_stairs(drops[key], scale_factor)
		var car = cars.filter(func(other): return other.at < 0.1*key.x and other.at+other.size > 0.1*key.x)
		if count == 0 or car.is_empty() or !car[0].get("is_visible", false):
			continue
		var frame = floor_at(0.1*key.x)
		var edge = 0.5*Models.CARS[car[0].model][1]
		for i in range(count):
			if index == MAX_STAIRS:
				break
			var out = min((i+0.5)*Models.STAIR_DEPTH, door_opening*count*Models.STAIR_DEPTH)
			var place = Vector3(key.y*(edge+out)*scale_factor, -drops[key]*(i+1)/(count+1), 0)
			meshes.stair.set_instance_transform(index, frame*Transform3D(Basis(Vector3.UP, 0.0 if key.y > 0 else PI).scaled(scale_factor*Vector3.ONE), place))
			meshes.stair.set_instance_custom_data(index, Color(0, WHITE, 0, 0))
			index += 1
	meshes.stair.visible_instance_count = index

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
