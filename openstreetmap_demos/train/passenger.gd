extends AnimatableBody3D

# The player on board of a train that runs on its own, who walks through its cars, sits down, and goes in and out of the open doors. driver.gd adds one, and trains are within reach while they wait at a station

const Trains = preload("res://addons/openstreetmap/trains.gd")
const Models = preload("res://addons/openstreetmap/train_models.gd")
const Person = preload("res://openstreetmap_demos/person/person.gd")
const Human = preload("res://openstreetmap_demos/person/human.tscn")
const Rider = preload("res://openstreetmap_demos/bicycle/rider.gd")
const Camera = preload("res://openstreetmap_demos/train/passenger_camera.gd")

# These are in units and radians
const WALK_SPEED = 5.0
const TURN_SPEED = 1.7
const RADIUS = 0.29
# People this close to the outside of an open door walk in
const DOOR_REACH = 0.5
# Benches this close along the aisle have a free seat
const SEAT_REACH = 0.7
# Meters from the place of a person on a bench to its front, and lengths of the legs of the figure in units
const BENCH_FRONT = 0.3
const THIGH = 0.3
const SHIN = 0.4
const UPRIGHT = { "Hips": -0.05, "Spine": 0.0, "Spine1": 0.03, "Spine2": 0.05, "Neck": 0.05, "Head": 0.0 }

# The driver node reads and sets these, like those of a physics body
var is_driven = false:
	set(value):
		is_driven = value
		model.visible = value
		is_out = false
		leave_bench()
var freeze = true
var linear_velocity = Vector3.ZERO
var angular_velocity = Vector3.ZERO
var map
var trains = null
# The controls at the ends of the train
var cab = null
# Distance behind the nose of the train, and to the right of the middle of the aisle
var behind = 0.0
var across = 0.0
# The direction that the person looks in, where zero is the front of the train
var facing = 0.0
var model = null
var camera = null
# The bench where the person sits with its place in the train, or null
var bench = null
# The figure that sits
var sitter = null
# Tells driver.gd that the person walked out of a door
var is_out = false

func _init():
	sync_to_physics = false
	collision_layer = 0
	collision_mask = 0
	process_mode = Node.PROCESS_MODE_DISABLED
	# Trains have to move first in each frame
	process_priority = 10
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	model = Human.instantiate()
	model.scale = 0.3*Vector3.ONE
	model.visible = false
	add_child(model)
	sitter = Rider.new()
	sitter.back = UPRIGHT
	sitter.visible = false
	add_child(sitter)
	var base = Node3D.new()
	base.name = "cambase"
	add_child(base)
	camera = Camera.new()
	camera.name = "Camera"
	base.add_child(camera)

func get_scale_factor() -> float:
	return osm.units_per_meter(int(trains.map.y))

func get_cars() -> Array:
	return trains.cars.filter(func(car): return car.model in Trains.PASSENGER_CARS and car.get("is_visible", false)) if is_instance_valid(trains) else [ ]

# Returns the distance to the closest open car, and a far one while no train waits
func get_distance(point: Vector3) -> float:
	trains = get_tree().get_first_node_in_group(Trains.SCHEDULED)
	var best = INF
	if trains == null or !trains.is_boarding():
		return best
	for car in get_cars():
		var frame = (trains.global_transform*trains.car_floor(car, car.at+0.5*car.size))
		var local = frame.affine_inverse()*point
		var distance = Vector3(max(abs(local.x)-2.0, 0.0), 0.0, max(abs(local.z)-0.5*car.size, 0.0)).length()
		if distance < best and abs(local.y) < 6.0:
			best = distance
			enter(car, local)
	if best < INF:
		trains.seat = self
		stand()
	return best

# Goes through the closest door, and looks at the opposite one
func enter(car: Dictionary, from: Vector3):
	var nearest = INF
	for door in get_car_doors(car):
		if abs(door-car.at-0.5*car.size-from.z) < nearest:
			nearest = abs(door-car.at-0.5*car.size-from.z)
			behind = door
	across = 0.0
	is_out = false
	facing = 0.5*PI if from.x > 0 else -0.5*PI
	camera.look_forward(facing)

# Takes over a person who walks towards an open door, and returns false for everybody else
func walk_in(person) -> bool:
	trains = get_tree().get_first_node_in_group(Trains.SCHEDULED)
	if trains == null or !trains.is_boarding() or trains.door_opening < 0.7:
		return false
	var factor = get_scale_factor()
	for car in get_cars():
		if car.place.origin.distance_to(trains.global_transform.affine_inverse()*person.global_position) > 0.5*car.size+5.0:
			continue
		for door in get_car_doors(car):
			var frame = trains.global_transform*trains.floor_at(door)
			var local = frame.affine_inverse()*person.global_position
			var side = 1 if local.x > 0 else -1
			var end = get_door_end(car, door, side)
			var ahead = person.get_direction()
			if end < 0.0 or abs(local.z) > 0.5*Models.DOOR_WIDTH*factor or abs(local.x) > end+DOOR_REACH or abs(local.y) > trains.MAX_DROP*factor or frame.basis.x.dot(Vector3(ahead.x, 0, ahead.y))*side > -0.3:
				continue
			behind = clamp(door+local.z, door-0.5*Models.DOOR_WIDTH*factor+RADIUS, door+0.5*Models.DOOR_WIDTH*factor-RADIUS)
			across = side*min(abs(local.x), end)
			var view = frame.basis.inverse()*Vector3(ahead.x, 0, ahead.y)
			facing = atan2(-view.x, -view.z)
			camera.look_forward(facing)
			trains.seat = self
			stand()
			return true
	return false

# Returns how far the stairs outside of an open door reach from the middle of the train, or -1 when nobody can get out there
func get_door_end(car: Dictionary, door: float, side: int) -> float:
	var drop = trains.drops.get(trains.drop_key(door, side))
	if drop == null or !(side in trains.open_sides) or trains.door_opening < 0.7:
		return -1.0
	var factor = get_scale_factor()
	return (0.5*Models.CARS[car.model][1]+trains.count_stairs(drop, factor)*Models.STAIR_DEPTH)*factor+RADIUS

func get_car_doors(car: Dictionary) -> Array:
	return trains.list_doors(car)

# Returns the way out beside a place in the train as its door, its car and how far it leads, or nothing
func find_way_out(at: float, side: int) -> Dictionary:
	for car in get_cars():
		for door in get_car_doors(car):
			var end = get_door_end(car, door, side)
			if end > 0.0 and abs(at-door) < 0.5*Models.DOOR_WIDTH*get_scale_factor()-0.1:
				return { car = car, door = door, end = end }
	return { }

# Returns the bench beside a place in the aisle, or null
func find_bench():
	var factor = get_scale_factor()
	var best = null
	var nearest = SEAT_REACH*factor
	for car in get_cars():
		for seat in Models.list_seats(car.model):
			var turn = -1.0 if car.is_flipped else 1.0
			var at = car.at+0.5*car.size+turn*(seat.z+0.3)*factor
			var side = turn*seat.x*factor
			var distance = abs(at-behind)+(0.0 if side*across > 0.0 else 0.1)
			if distance < nearest:
				nearest = distance
				# The aisle side of the bench is free
				best = { behind = at, across = side*0.85, facing = 0.0 if turn > 0.0 else PI }
	return best

func leave_bench():
	if bench != null and is_instance_valid(trains):
		across = signf(across)*0.1
	bench = null
	sitter.visible = false

# Returns what the use_vehicle action does here, or an empty text
func get_offer() -> String:
	if bench != null:
		return "Stand up"
	if cab.is_within_reach(behind):
		return cab.entry
	var is_beside_door = get_cars().any(func(car): return get_car_doors(car).any(func(door): return abs(door-behind) < get_scale_factor()))
	if can_leave() and (is_beside_door or find_bench() == null):
		return "Get out"
	return "Sit down" if find_bench() != null else ""

# Returns the controls when the person stands in front of them
func get_next():
	return cab if bench == null and cab.is_within_reach(behind) else null

# Puts a person who drove the train into the aisle behind the controls
func stand_in_front(train):
	trains = train
	trains.seat = self
	behind = get_range().x
	across = 0.0
	facing = 0.0
	camera.look_forward(facing)
	stand()

# Returns false when the person gets out
func use() -> bool:
	if bench != null:
		leave_bench()
		return true
	if get_offer() != "Sit down":
		return false
	bench = find_bench()
	behind = bench.behind
	across = bench.across
	facing = bench.facing
	camera.look_forward(facing, 0.35)
	# The knees reach over the front of the bench, wherever that is for people of this size
	var front = -BENCH_FRONT*get_scale_factor()
	var top = Models.SEAT_HEIGHT*get_scale_factor()+0.03
	sitter.pose(Vector3(0, top, front+THIGH), [ -1, 1 ].map(func(side): return Vector3(0.1*side, max(0.0, top-SHIN), front-0.16)), [ -1, 1 ].map(func(side): return Vector3(0.13*side, top+0.14, front+0.06)))
	return true

# Returns how far things get from the middle of the train at a place, with some space to the walls and seats
func get_room(at: float, space: float, is_above_seats: bool = false) -> float:
	var factor = get_scale_factor()
	for car in get_cars():
		if at > car.at+0.2*factor and at < car.at+car.size-0.2*factor:
			var is_wide = is_above_seats or get_car_doors(car).any(func(door): return abs(at-door) < 0.5*Models.DOOR_WIDTH*factor-0.1)
			return (0.5*Models.CARS[car.model][1]-Models.WALL if is_wide else Models.AISLE)*factor-space
	return Models.PASSAGE*factor-space

# Returns how far people can go to the front and to the back of the train
func get_range() -> Vector2:
	var factor = get_scale_factor()
	var riding = get_cars()
	var ends = Vector2(INF, -INF)
	for car in riding:
		var cab = Models.INTERIORS[car.model].cab*factor
		ends.x = min(ends.x, car.at+(0.0 if car.is_flipped else cab))
		ends.y = max(ends.y, car.at+car.size-(cab if car.is_flipped else 0.0))
	return ends+Vector2(1, -1)*(RADIUS+0.15*factor)

# Returns the height of the ceiling above the floor
func get_height() -> float:
	var room = Models.INTERIORS[get_cars()[0].model]
	return (room.eave-room.floor)*get_scale_factor()

# The train calls this when its back becomes its front, with its length
func turn_around(length: float):
	behind = length-behind
	across = -across
	if bench != null:
		bench = { behind = behind, across = across, facing = bench.facing+PI }
	facing += PI
	camera.yaw += PI

func stand():
	global_transform = (trains.global_transform*trains.floor_at(behind)).translated_local(Vector3(across, -get_descent(), 0)).rotated_local(Vector3.UP, PI+facing)
	# The figure on the bench looks the other way than the one that walks
	sitter.transform = Transform3D(Basis(Vector3.UP, PI), Vector3.ZERO)

# Returns how far down the stairs the person is
func get_descent() -> float:
	var side = 1 if across > 0.0 else -1
	var way_out = find_way_out(behind, side)
	if way_out.is_empty():
		return 0.0
	var edge = 0.5*Models.CARS[way_out.car.model][1]*get_scale_factor()
	return trains.drops[trains.drop_key(way_out.door, side)]*clamp(inverse_lerp(edge, max(way_out.end-RADIUS, edge+0.2), abs(across)), 0.0, 1.0)

func _process(delta):
	if !is_driven or get_cars().is_empty():
		linear_velocity = Vector3.ZERO
		return
	var input = Person.read_direction()
	if bench != null:
		if abs(input.y) > 0.6:
			leave_bench()
		else:
			camera.turn(-TURN_SPEED*input.x*delta)
			stand()
			linear_velocity = trains.speed*trains.get_direction()
			camera.follow(self, delta)
			model.visible = false
			sitter.visible = camera.side > camera.CLOSEST
			return
	camera.turn(-TURN_SPEED*input.x*delta)
	# Sideways keys turn the view, because the aisle has no room for steps to the side
	var step = Vector2(0.3*input.x, input.y).rotated(-camera.yaw)*WALK_SPEED*delta
	var ends = get_range()
	behind = clamp(behind+step.y, ends.x, ends.y)
	var room = max(get_room(behind, RADIUS), 0.0)
	var limits = [ -1, 1 ].map(func(side): return max(room, find_way_out(behind, side).get("end", 0.0)))
	across = clamp(move_toward(across, clamp(across, -limits[0], limits[1]), 0.1)+step.x, -max(limits[0], abs(across)-0.1), max(limits[1], abs(across)-0.1))
	# Nobody walks along the train on its stairs
	if abs(across) > room+0.05:
		var way_out = find_way_out(behind-step.y, 1 if across > 0.0 else -1)
		if !way_out.is_empty():
			var free = 0.5*Models.DOOR_WIDTH*get_scale_factor()-0.12
			behind = clamp(behind, way_out.door-free, way_out.door+free)
			is_out = abs(across) > way_out.end-0.05
	if step.length() > 0.2*WALK_SPEED*delta:
		facing = lerp_angle(facing, atan2(-step.x, -step.y), 1.0-exp(-12.0*delta))
	model.anim("Walk" if step.length() > 0.2*WALK_SPEED*delta else "Idle")
	stand()
	linear_velocity = trains.speed*trains.get_direction()
	camera.follow(self, delta)

func _physics_process(_delta):
	if is_driven:
		map.set_center(Vector2(position.x, position.z))

# The HUD shows these lines
func get_notice() -> Array:
	return trains.get_notice() if is_instance_valid(trains) and trains.route != null else [ ]

func can_leave() -> bool:
	return !is_instance_valid(trains) or trains.speed < 0.5

# Lists places outside of the doors, and the closest one comes first
func get_doors() -> Array:
	var factor = get_scale_factor()
	var places = [ ]
	var side_out = 1 if across > 0.0 else -1
	var way_out = find_way_out(behind, side_out)
	if is_out and !way_out.is_empty():
		places.append([ -1.0, trains.global_transform*trains.floor_at(behind)*Vector3(side_out*(way_out.end+0.1), -get_descent(), 0) ])
	for car in get_cars():
		for door in get_car_doors(car):
			for side in [ 1, -1 ]:
				for out in [ 0.7, 1.4 ]:
					places.append([ abs(door-behind)+0.01*places.size()+(0.0 if side in trains.open_sides else 1000.0), trains.global_transform*trains.floor_at(door)*Vector3(side*(0.5*Models.CARS[car.model][1]+out)*factor, 0.0, 0) ])
	places.sort_custom(func(a, b): return a[0] < b[0])
	return places.map(func(place): return global_transform.affine_inverse()*place[1])
