extends Node3D

# Fills the streets around the center of the map with a few cars, cyclists and pedestrians. The map adds this scene when openstreetmap/traffic is on in the project settings

const Lanes = preload("res://addons/openstreetmap/traffic_lanes.gd")
const Models = preload("res://addons/openstreetmap/traffic_models.gd")
const Trains = preload("res://addons/openstreetmap/trains.gd")

# The most that move at the same time, and quiet areas get fewer
@export var cars : int = 16
@export var cyclists : int = 5
@export var pedestrians : int = 20
# Everyone stays within this distance of the center, in scene units
@export var radius : float = 260.0
# One road user for this many scene units of lanes
@export var car_spacing : float = 130.0
@export var cyclist_spacing : float = 400.0
@export var pedestrian_spacing : float = 90.0
# Lets a train pass every few minutes where there are railways
@export var has_trains : bool = true
@export var material : Material
# Traffic lights and cars share a clock through this material
@export var signs_material : ShaderMaterial

# Traffic brakes for all nodes in this group, and its cars are only solid near them
const OBSTACLES = "traffic_obstacles"

const CAR_MODELS = [ "sedan", "sedan", "hatchback", "suv", "suv", "pickup", "van" ]
const CAR_TINTS = [ 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 5, 6, 7, 11 ]
const TURN_ACCELERATION = 2.4
const BRAKING = 3.5
const HARD_BRAKING = 8.0
const ACCELERATION = 2.2
# Speeds in meters per second
const WALKING_SPEED = 1.35
const CYCLING_SPEED = 4.8
# Divided roads have connections up to this long between both sides, in units
const DIVIDER_LENGTH = 40.0
const STOP_SECONDS = 1.2
# Free space between two cars that wait, in scene units
const GAP = 1.8
# Trains need this much room beside the middle of the track, in scene units
const TRACK_DISTANCE = 4.5
# Trams in the street need this much room beside their middle
const TRAM_ROOM = 2.1
# Lanes can be this far from the middle of a crossing
const ROAD_WIDTH = 14.0
# Bodies exist for cars that are closer than this to an obstacle
const SOLID_DISTANCE = 45.0
# Nobody appears closer than this, except right after a map loads
const HIDDEN_DISTANCE = 120.0
# Those that can't move for this many seconds disappear once nobody is near
const PATIENCE = 30.0

class RoadUser:
	var kind : int
	var model : String
	var custom : Color
	var length = 0.5
	var width = 0.5
	# Distance between both axles, and people turn around a short one
	var reach = 0.3
	var pace = 1.0
	var side = 0.0
	var lane
	# Where the tile of the lane is
	var origin : Vector3
	var points : PackedVector3Array
	var lengths : PackedFloat32Array
	var at = 0.0
	# The lane that follows, and how fast to drive on the way there
	var next = null
	# The turn that led to the current lane, in radians
	var last_turn = 0.0
	var turn_speed = 100.0
	var is_turning = false
	var junction = null
	var next_halt = 0
	var waited = 0.0
	var stuck = 0.0
	var speed = 0.0
	var limit = 0.0
	var blocker = null
	var is_braking = false
	var front : Vector3
	var rear : Vector3
	var direction = Vector3.FORWARD
	var body : AnimatableBody3D = null

	func middle() -> Vector3:
		return 0.5*(front+rear)

var users : Array[RoadUser] = [ ]
# Who drives across a junction right now, and others wait for them
var junctions = { }
# Seconds for the traffic lights
var clock = 0.0
var meshes = { }
var trains = null
var frame = 0
var age = 0.0
var random = RandomNumberGenerator.new()
@onready var map = get_parent()

func _ready():
	random.randomize()
	for kind in [ [ "pedestrian", pedestrians ], [ "cyclist", cyclists ] ]+Models.CARS.keys().map(func(model): return [ model, cars ]):
		var instance = MultiMeshInstance3D.new()
		var multimesh = MultiMesh.new()
		multimesh.transform_format = MultiMesh.TRANSFORM_3D
		multimesh.use_custom_data = true
		multimesh.use_colors = true
		multimesh.mesh = Models.pedestrian(material) if kind[0] == "pedestrian" else Models.cyclist(material) if kind[0] == "cyclist" else Models.car(kind[0], material)
		multimesh.instance_count = kind[1]
		multimesh.visible_instance_count = 0
		# The compatibility renderer drops the colors of the mesh without these
		for i in range(kind[1]):
			multimesh.set_instance_color(i, Color.WHITE)
		multimesh.custom_aabb = AABB(Vector3(-100000, -1000, -100000), Vector3(200000, 2000, 200000))
		instance.multimesh = multimesh
		add_child(instance)
		meshes[kind[0]] = multimesh
	if has_trains:
		trains = Trains.new()
		trains.name = "Trains"
		trains.material = material
		add_child(trains)

func _exit_tree():
	signs_material.set_shader_parameter("clock", -1.0)

# Call this after the scene moved to another place
func clear():
	for user in users:
		if user.body != null:
			user.body.queue_free()
	users.clear()
	junctions.clear()
	age = 0.0
	if trains != null:
		trains.clear()

func _process(delta):
	# Slow frames must not let anyone jump
	delta = min(delta, 0.1)
	clock = fmod(clock+delta, 4000.0)
	signs_material.set_shader_parameter("clock", clock)
	frame += 1
	add_users(delta)
	var obstacles = find_obstacles()
	for i in range(users.size()-1, -1, -1):
		var user = users[i]
		if (i+frame)%3 == 0:
			user.limit = find_limit(user, obstacles, 3*delta)
		if !move(user, delta) or is_lost(user):
			remove(i)
	draw_users()

# Tiles that have lanes at the moment
func loaded_tiles() -> Array:
	return map.tiles.filter(func(tile): return tile.is_visible() and tile.data.has("traffic"))

func add_users(delta):
	var tiles = loaded_tiles()
	if tiles.is_empty() or map.is_center_missing():
		return
	age += delta
	var center = Vector3(map.center.x, 0, map.center.y)
	var counts = { Lanes.CAR: 0, Lanes.CYCLIST: 0, Lanes.PEDESTRIAN: 0 }
	for user in users:
		counts[user.kind] += 1
	var area = PI*radius*radius/(tiles.size()*osm.TILE_SIZE*osm.TILE_SIZE)
	for kind in [ [ Lanes.CAR, cars, car_spacing ], [ Lanes.CYCLIST, cyclists, cyclist_spacing ], [ Lanes.PEDESTRIAN, pedestrians, pedestrian_spacing ] ]:
		var total = tiles.reduce(func(sum, tile): return sum+tile.data.traffic.lengths[kind[0]], 0.0)*area
		if counts[kind[0]] >= min(kind[1], ceili(total/kind[2])):
			continue
		for attempt in range(12 if age < 3.0 else 4):
			var offset = Vector2.from_angle(random.randf_range(0, TAU))*radius*sqrt(random.randf())
			var place = center+Vector3(offset.x, 0, offset.y)
			for tile in tiles:
				var local = place-tile.position
				if local.x < 0 or local.z < 0 or local.x >= osm.TILE_SIZE or local.z >= osm.TILE_SIZE:
					continue
				var lane = tile.data.traffic.lanes.pick_random() if !tile.data.traffic.lanes.is_empty() else null
				if lane != null and lane.users & kind[0] and (kind[0] != Lanes.CAR or !is_dead_end({ lane = lane, origin = tile.position })) and random.randf() < lane.lengths[-1]/60.0:
					var at = random.randf()*lane.lengths[-1]
					if can_appear(tile.position+Lanes.place_at(lane.points, lane.lengths, at), center):
						add_user(kind[0], lane, tile.position, at)
						return

func can_appear(place: Vector3, center: Vector3) -> bool:
	var distance = Vector2(place.x-center.x, place.z-center.z).length()
	if distance > radius or distance < (18.0 if age < 3.0 else HIDDEN_DISTANCE):
		return false
	var camera = get_viewport().get_camera_3d()
	if age >= 3.0 and distance < 0.85*radius and camera != null and camera.is_position_in_frustum(to_global(place)):
		return false
	return users.all(func(user): return user.front.distance_squared_to(place) > 150.0)

func add_user(kind: int, lane, origin: Vector3, at: float):
	var user = RoadUser.new()
	user.kind = kind
	user.pace = random.randf_range(0.85, 1.1)
	if kind == Lanes.CAR:
		user.model = CAR_MODELS[random.randi()%CAR_MODELS.size()]
		var size = Models.CARS[user.model]
		user.length = size[0]
		user.width = size[1]
		user.reach = 0.62*size[0]
		user.custom = Color(0, CAR_TINTS[random.randi()%CAR_TINTS.size()], -1, 0)
	elif kind == Lanes.CYCLIST:
		user.model = "cyclist"
		user.length = 1.7
		user.reach = 1.0
		user.custom = Color(random.randf(), random.randi()%16, random.randi()%6, random.randi()%4)
	else:
		user.model = "pedestrian"
		user.side = random.randf_range(-0.2, 0.2)*lane.width
		user.custom = Color(random.randf(), random.randi()%16, [ 1, 3, 12, 12, 13, 7 ][random.randi()%6], random.randi()%4)
	enter(user, lane, origin, at)
	user.front = Lanes.place_at(user.points, user.lengths, at)
	user.direction = (Lanes.place_at(user.points, user.lengths, at+0.2)-Lanes.place_at(user.points, user.lengths, at-0.2)).normalized()
	user.rear = user.front-user.direction*user.reach
	user.speed = 0.7*wanted_speed(user)
	user.limit = user.speed
	users.append(user)

func remove(index: int):
	var user = users[index]
	if user.junction != null and junctions.get(user.junction) == user:
		junctions.erase(user.junction)
	if user.body != null:
		user.body.queue_free()
	users.remove_at(index)

func is_lost(user) -> bool:
	var distance = Vector2(user.front.x, user.front.z).distance_to(map.center)
	return distance > 1.25*radius or (user.stuck > PATIENCE and distance > 60.0)

func wanted_speed(user) -> float:
	if user.kind == Lanes.PEDESTRIAN:
		return WALKING_SPEED*user.pace
	var speed = user.lane.speed if user.kind == Lanes.CAR else CYCLING_SPEED
	return speed*user.pace*osm.units_per_meter(int(map.y))

func enter(user, lane, origin: Vector3, at: float):
	user.lane = lane
	user.origin = origin
	user.points = Transform3D(Basis.IDENTITY, origin)*lane.points
	user.lengths = lane.lengths
	user.at = at
	user.is_turning = false
	user.next_halt = 0
	user.waited = 0.0
	while user.next_halt < lane.halts.size() and lane.halts[user.next_halt].at < at:
		user.next_halt += 1
	choose_next(user)

# Returns the lanes that begin where a lane ends, together with the origin of their tile
func find_following(user) -> Array:
	return find_lanes(user.kind, user.lane, user.origin)

func find_lanes(kind: int, from, origin: Vector3) -> Array:
	var result = [ ]
	var end = from.points[-1]+origin
	for tile in loaded_tiles():
		if from.end != null:
			for lane in tile.data.traffic.starts.get(from.end, [ ]):
				if lane.users & kind:
					result.append([ lane, tile.position ])
			continue
		var local = end-tile.position
		if local.x < -5 or local.z < -5 or local.x > osm.TILE_SIZE+5 or local.z > osm.TILE_SIZE+5:
			continue
		var cell = Lanes.cell_of(local)
		for x in range(-1, 2):
			for y in range(-1, 2):
				for lane in tile.data.traffic.borders.get(cell+Vector2i(x, y), [ ]):
					if lane.users & kind and lane.points[0].distance_to(local) < 3.0 and (lane.points[1]-lane.points[0]).dot(from.points[-1]-from.points[-2]) > 0:
						result.append([ lane, tile.position ])
	return result

func choose_next(user):
	user.next = null
	user.turn_speed = 100.0
	var end = user.points[-1]
	var ahead = flat(user.points[-1]-user.points[-2])
	var choices = { }
	var back = null
	for option in find_following(user):
		var start = option[0].points[0]+option[1]
		var turn = ahead.angle_to(flat(option[0].points[1]-option[0].points[0]))
		var distance = start.distance_to(end)
		if user.kind != Lanes.CAR and distance > (9.0 if user.kind == Lanes.PEDESTRIAN else 40.0)*osm.units_per_meter(int(map.y)):
			continue
		var choice = { lane = option[0], origin = option[1], turn = turn, distance = distance }
		if abs(turn) > 2.75 and option[0].road == user.lane.road or (user.kind == Lanes.CAR and abs(turn) > 2.75):
			if back == null or distance < back.distance:
				back = choice
			continue
		# Every road offers its closest lane
		var road = [ option[0].road, option[1], signf(turn) if abs(turn) > 0.6 else 0.0 ]
		if !choices.has(road) or choices[road].distance > distance:
			choices[road] = choice
	var allowed = choices.values().filter(func(choice): return can_turn(user, choice.turn) and !is_way_back(user, choice.turn))
	if allowed.is_empty():
		allowed = choices.values().filter(func(choice): return !is_way_back(user, choice.turn))
	if allowed.is_empty():
		allowed = choices.values()
	if allowed.is_empty():
		if back == null:
			return
		user.next = back
		user.turn_speed = 2.5
		return
	var weights = PackedFloat32Array(allowed.map(func(choice): return 0.001 if user.kind == Lanes.CAR and is_dead_end(choice) else 3.0 if abs(choice.turn) < 0.6 else 1.0))
	user.next = allowed[random.rand_weighted(weights)]
	var turn = abs(user.next.turn)
	if turn > 0.15:
		user.turn_speed = max(2.0, sqrt(TURN_ACCELERATION*user.next.distance/(2.0*sin(0.5*turn))))
	if user.kind == Lanes.CYCLIST and user.next.lane.crossing != "" and user.lane.crossing == "":
		# Slow enough to stop when a car comes
		user.turn_speed = min(user.turn_speed, 2.0)

# Two turns across the short piece between the sides of a divided road lead back to where a car came from
func is_way_back(user, turn: float) -> bool:
	return user.kind == Lanes.CAR and user.lengths[-1] < DIVIDER_LENGTH and abs(user.last_turn+turn) > 2.4

# Short roads that lead nowhere are only good for those who have no other way
func is_dead_end(choice) -> bool:
	if choice.lane.lengths[-1] > 80.0:
		return false
	return find_lanes(Lanes.CAR, choice.lane, choice.origin).all(func(option): return (option[0].road == choice.lane.road and option[0].start == choice.lane.end) or (choice.lane.lengths[-1] < DIVIDER_LENGTH and abs(choice.get("turn", 0.0)+turn_between(choice.lane, option[0])) > 2.4))

static func turn_between(lane, next) -> float:
	return flat(lane.points[-1]-lane.points[-2]).angle_to(flat(next.points[1]-next.points[0]))

static func flat(v: Vector3) -> Vector2:
	return Vector2(v.x, v.z)

static func can_turn(user, turn: float) -> bool:
	if user.kind == Lanes.PEDESTRIAN:
		return true
	var name = "through" if abs(turn) < 0.6 else "right" if turn > 0 else "left"
	if !user.lane.turns.is_empty():
		return user.lane.turns.any(func(other): return other.contains(name))
	return name == "through" or (user.lane.may_turn_right if turn > 0 else user.lane.may_turn_left)

# Moves along the path, and returns false where it ends for good
func move(user, delta: float) -> bool:
	var change = user.limit-user.speed
	user.speed = max(0.0, move_toward(user.speed, user.limit, (HARD_BRAKING if change < 0 else ACCELERATION)*delta))
	user.is_braking = change < -0.4 or user.speed < 0.2
	user.stuck = user.stuck+delta if user.speed < 0.2 else 0.0
	user.at += user.speed*delta
	while user.at > user.lengths[-1]:
		var rest = user.at-user.lengths[-1]
		if user.is_turning:
			finish_turn(user, rest)
		elif user.next == null:
			return false
		else:
			start_turn(user, rest)
	var target = Lanes.place_at(user.points, user.lengths, user.at)
	if user.side != 0:
		var along = (target-user.rear).normalized()
		target = user.front.lerp(target+user.side*Vector3(-along.z, 0, along.x), 1.0-exp(-3.0*delta))
	user.front = target
	# The rear follows the front like a trailer
	var back = user.rear-user.front
	if back.length_squared() > 0.0001:
		user.rear = user.front+back.normalized()*user.reach
		user.direction = -back.normalized()
	if user.kind == Lanes.CAR:
		user.custom.a = 1.0 if user.is_braking else 0.0
	elif user.speed > 0.1:
		user.custom.r = fposmod(user.custom.r+user.speed*delta/(1.45 if user.kind == Lanes.PEDESTRIAN else 3.0*TAU*Models.WHEEL_RADIUS), 1.0)
	else:
		user.custom.r = move_toward(user.custom.r, roundf(2.0*user.custom.r)*0.5, delta)
	return true

# Leads to the next lane in a curve
func start_turn(user, rest: float):
	var next = user.next
	var from = user.points[-1]
	var to = next.lane.points[0]+next.origin
	var distance = from.distance_to(to)
	if distance < 5.0 and abs(next.turn) < 0.6 and next.lane.lengths[-1] > 12.0 and user.kind != Lanes.PEDESTRIAN and distance > 0.4:
		# Shifts over to a lane beside this one
		next.skip = 9.0
		to = Lanes.place_at(next.lane.points, next.lane.lengths, 9.0)+next.origin
		distance = from.distance_to(to)
	if distance < 0.1:
		finish_turn(user, rest)
		return
	var reach = 0.4*distance
	var leave = from+(from-user.points[-2]).normalized()*reach
	var arrive = to-(next.lane.points[1]-next.lane.points[0]).normalized()*reach
	if user.kind == Lanes.PEDESTRIAN:
		leave = from.lerp(to, 0.33)
		arrive = from.lerp(to, 0.67)
	var points = PackedVector3Array()
	for i in range(11):
		var p = from.bezier_interpolate(leave, arrive, to, i/10.0)
		points.append(Vector3(p.x, lerp(from.y, to.y, i/10.0), p.z))
	user.points = points
	user.lengths = Lanes.lengths_of(points)
	user.at = rest
	user.is_turning = true

func finish_turn(user, rest: float):
	if user.junction != null:
		if junctions.get(user.junction) == user:
			junctions.erase(user.junction)
		user.junction = null
	var next = user.next
	user.last_turn = next.turn
	enter(user, next.lane, next.origin, next.get("skip", 0.0)+rest)

# Returns the speed that still allows a stop within a distance
static func speed_before(distance: float, end_speed = 0.0) -> float:
	return sqrt(end_speed*end_speed+2.0*BRAKING*max(distance, 0.0))

# Returns 0 for red, 1 for yellow and 2 for green, like the shader of the lights
func light_at(phase: int) -> int:
	var time = fposmod(clock/signs_material.get_shader_parameter("cycle_seconds")+0.5*phase, 1.0)
	return 2 if time < 0.4 else 1 if time < 0.48 else 0

func find_limit(user, obstacles: Array, delta: float) -> float:
	var limit = wanted_speed(user)
	var nose = 0.5*(user.length-user.reach)
	if user.is_turning:
		limit = min(limit, user.turn_speed)
	else:
		var rest = user.lengths[-1]-user.at
		if user.next != null:
			limit = min(limit, speed_before(rest, user.turn_speed))
		var halt_distance = find_halt(user, nose, delta)
		limit = min(limit, speed_before(halt_distance))
		if user.kind == Lanes.CAR and user.next != null and user.next.distance > 6.0:
			var free_distance = claim_junction(user, rest-nose, halt_distance)
			limit = min(limit, speed_before(free_distance))
	limit = min(limit, find_gap(user, obstacles))
	if trains != null and user.kind != Lanes.PEDESTRIAN:
		limit = min(limit, speed_before(find_closed_track(user)))
	return limit if limit > 0.15 else 0.0

# Returns how far away the next closed light, stop line or railway crossing is
func find_halt(user, nose: float, delta: float) -> float:
	var halts = user.lane.halts
	while user.next_halt < halts.size() and halts[user.next_halt].at-user.at-nose <= 1.0 and is_halt_open(user, halts[user.next_halt], halts[user.next_halt].at-user.at-nose, delta):
		user.next_halt += 1
		user.waited = 0.0
	for i in range(user.next_halt, halts.size()):
		var distance = halts[i].at-user.at-nose
		if !is_halt_open(user, halts[i], distance, delta if i == user.next_halt and distance <= 2.0 else 0.0):
			return max(0.0, distance-0.2)
	return find_halt_behind_turn(user, nose)

func is_halt_open(user, halt, distance: float, delta: float) -> bool:
	if halt.kind == "traffic_signals":
		var light = light_at(halt.phase)
		var is_open = light == 2 or (light == 1 and user.kind != Lanes.PEDESTRIAN and user.speed*user.speed > 2.0*HARD_BRAKING*0.6*distance)
		if !is_open:
			# Waiting at a red light is fine
			user.stuck = 0.0
		return is_open
	if halt.kind == "stop":
		if user.speed < 0.3 and distance < 2.0:
			user.waited += delta
		return user.waited > STOP_SECONDS
	if halt.kind == "railway":
		var is_closed = trains != null and distance > -1.0 and can_stop(user, distance) and (trains.is_closed(halt.tracks) or is_exit_blocked(user, halt, distance))
		if is_closed:
			user.stuck = 0.0
		return !is_closed
	if halt.kind == "crossing":
		user.waited += delta
		return user.waited > 10.0 or !is_car_coming(user)
	return true

static func can_stop(user, distance: float) -> bool:
	return user.speed*user.speed <= 2.0*HARD_BRAKING*max(distance, 0.0)+2.5

# Catches those who come through short lanes too fast for the stop line, as long as they can still stop
func find_closed_track(user) -> float:
	var middle = user.middle()
	var nearest = INF
	for place in trains.closed_places:
		var way = place[0]-middle
		var angle = user.direction.cross(place[1]).y
		# Streets beside the track stay open
		if abs(angle) < 0.35 or abs(way.y) > 3.0:
			continue
		var along = way.cross(place[1]).y/angle
		if along <= 0.0 or along > 50.0 or (way-along*user.direction).length() > ROAD_WIDTH:
			continue
		var distance = along-0.5*user.length-TRACK_DISTANCE/abs(angle)
		if distance > -1.8 and can_stop(user, distance):
			nearest = min(nearest, max(0.0, distance))
			user.stuck = 0.0
	return nearest

# Tracks right behind a junction stop those who want to turn towards them
func find_halt_behind_turn(user, nose: float) -> float:
	if trains == null or user.next == null or user.kind == Lanes.PEDESTRIAN:
		return INF
	for halt in user.next.lane.halts:
		if halt.kind == "railway" and halt.at < user.length+2.0 and trains.is_closed(halt.tracks):
			var line = user.lengths[-1]
			if user.next_halt < user.lane.halts.size():
				line = user.lane.halts[-1].at
			var distance = line-user.at-nose
			if distance > -1.0 and can_stop(user, distance):
				user.stuck = 0.0
				return max(0.0, distance-0.2)
	return INF

# Cars don't stop on tracks when there's no room behind them
func is_exit_blocked(user, halt, distance: float) -> bool:
	if user.kind != Lanes.CAR:
		return false
	var needed = halt.length+user.length+1.0
	if user.lane.halts.any(func(next): return next.kind == "traffic_signals" and next.at > halt.at and next.at-halt.at < needed and light_at(next.phase) != 2):
		return true
	return users.any(func(other): return other != user and other.lane == user.lane and other.speed < 1.0 and other.at-other.length > user.at and other.at-other.length < user.at+distance+needed)

# Only one car crosses a junction at a time, and others from the same lane may follow it
func claim_junction(user, rest: float, halt_distance: float) -> float:
	var node = user.lane.end
	if node == null:
		return INF
	var other = junctions.get(node)
	if halt_distance < INF or rest > 0.15*user.speed*user.speed+8.0:
		if other == user:
			junctions.erase(node)
		return INF
	if other == null or other == user or other.lane == user.lane:
		junctions[node] = user
		user.junction = node
		return INF
	return max(0.0, rest-0.3)

func is_car_coming(user) -> bool:
	var middle = Lanes.place_at(user.points, user.lengths, 0.5*user.lengths[-1])
	for other in users:
		if other.kind == Lanes.CAR and other.speed > 1.0:
			var way = middle-other.front
			var distance = way.length()
			if distance < 4.0*other.speed+4.0 and way.dot(other.direction) > 0.7*distance:
				return true
	return false

func find_obstacles() -> Array:
	return get_tree().get_nodes_in_group(OBSTACLES).filter(func(node): return node is Node3D and node.is_inside_tree()).map(func(node):
		var is_person = node is CharacterBody3D
		return { place = to_local(node.global_position), size = Vector2(0.8, 0.8) if is_person else Vector2(2.0, 4.8), is_train = node.is_in_group(Trains.DRIVEN) })

# Returns the speed that keeps a gap to everything ahead
func find_gap(user, obstacles: Array) -> float:
	var limit = INF
	var middle = user.middle()
	var ahead = user.direction
	user.blocker = null
	for obstacle in obstacles:
		var way = obstacle.place-middle
		var along = way.dot(ahead)
		if along > 0 and along < 60 and abs(way.y) < 3.0 and abs(way.cross(ahead).y) < 0.5*(user.width+obstacle.size.x)+0.3:
			limit = min(limit, speed_before(along-0.5*(user.length+obstacle.size.y)-GAP))
	for place in trains.street_places if trains != null else [ ]:
		var way = place[0]-middle
		var along = way.dot(ahead)
		if along > 0 and along < 60 and abs(way.y) < 3.0 and abs(way.cross(ahead).y) < 0.5*user.width+TRAM_ROOM:
			limit = min(limit, speed_before(along-0.5*user.length-TRAM_ROOM-GAP, max(0.0, ahead.dot(place[1]))))
	if user.kind == Lanes.PEDESTRIAN:
		return limit
	# Whoever leaves an ending lane lets the others go first
	var is_merging = user.next != null and abs(user.next.turn) < 0.6 and user.next.distance > 2.0 and user.next.distance < 6.0 and !user.is_turning and user.lengths[-1]-user.at < 25.0
	for other in users:
		if other == user or other.blocker == user:
			continue
		var way = other.middle()-middle
		if abs(way.x) > 50 or abs(way.z) > 50 or abs(way.y) > 3.0:
			continue
		var along = way.dot(ahead)
		var same = ahead.dot(other.direction)
		var beside = abs(way.cross(ahead).y)
		if is_merging and other.kind == Lanes.CAR and same > 0.8 and along < 9.0 and along > -9.0-2.0*other.speed and beside < 5.0:
			limit = min(limit, speed_before(user.lengths[-1]-user.at-1.0))
		if along <= 0 or (same < -0.5 and other.kind != Lanes.PEDESTRIAN) or beside > 0.5*(user.width+other.width)+(2.2 if other.kind != Lanes.CAR and other.lane.crossing != "" and !other.is_turning and other.speed > 0 else 0.3):
			continue
		var speed = speed_before(along-0.5*(user.length+other.length)-GAP, max(0.0, same)*other.speed)
		if speed < limit:
			limit = speed
			user.blocker = other if speed < 1.0 else null
	return limit

func draw_users():
	var counts = { }
	for user in users:
		var index = counts.get(user.model, 0)
		counts[user.model] = index+1
		meshes[user.model].set_instance_transform(index, place_of(user))
		meshes[user.model].set_instance_custom_data(index, user.custom)
	for model in meshes:
		meshes[model].visible_instance_count = counts.get(model, 0)

static func place_of(user) -> Transform3D:
	var direction = user.direction
	if user.kind == Lanes.PEDESTRIAN:
		direction.y = 0.0
	if abs(direction.y) > 0.9 or direction.length_squared() < 0.001:
		direction = Vector3.FORWARD
	return Transform3D(Basis.looking_at(direction), user.middle())

# Cars near an obstacle get a body that the player can bump into
func _physics_process(_delta):
	var obstacles = find_obstacles()
	for user in users:
		if user.kind != Lanes.CAR:
			continue
		var is_near = obstacles.any(func(obstacle): return obstacle.place.distance_to(user.front) < SOLID_DISTANCE)
		if is_near:
			if user.body == null:
				user.body = AnimatableBody3D.new()
				user.body.sync_to_physics = false
				var shape = CollisionShape3D.new()
				shape.shape = BoxShape3D.new()
				shape.shape.size = Vector3(user.width, 1.1, user.length)
				shape.position.y = 0.85
				user.body.add_child(shape)
				user.body.transform = place_of(user)
				add_child(user.body)
			else:
				user.body.transform = place_of(user)
		elif user.body != null:
			user.body.queue_free()
			user.body = null
