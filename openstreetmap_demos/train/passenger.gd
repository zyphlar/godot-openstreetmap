extends AnimatableBody3D

# The player on board of a train that runs on its own, who walks through its cars. driver.gd adds one, and trains are within reach while they wait at a station

const Trains = preload("res://addons/openstreetmap/trains.gd")
const Models = preload("res://addons/openstreetmap/train_models.gd")
const Person = preload("res://openstreetmap_demos/person/person.gd")
const Human = preload("res://openstreetmap_demos/person/human.tscn")
const Camera = preload("res://openstreetmap_demos/train/passenger_camera.gd")

# These are in units and radians
const WALK_SPEED = 5.0
const TURN_SPEED = 1.7
const RADIUS = 0.29

# The driver node reads and sets these, like those of a physics body
var is_driven = false:
	set(value):
		is_driven = value
		model.visible = value
var freeze = true
var linear_velocity = Vector3.ZERO
var angular_velocity = Vector3.ZERO
var map
var trains = null
# Distance behind the nose of the train, and to the right of the middle of the aisle
var behind = 0.0
var across = 0.0
# The direction that the person looks in, where zero is the front of the train
var facing = 0.0
var model = null
var camera = null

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
	facing = 0.5*PI if from.x > 0 else -0.5*PI
	camera.look_forward(facing)

# Lists the doors of a car as distances behind the nose of the train
func get_car_doors(car: Dictionary) -> Array:
	return Models.INTERIORS[car.model].doors.map(func(door): return car.at+0.5*car.size+(-door if car.is_flipped else door)*get_scale_factor())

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
	facing += PI
	camera.yaw += PI

func stand():
	global_transform = (trains.global_transform*trains.floor_at(behind)).translated_local(Vector3(across, 0, 0)).rotated_local(Vector3.UP, PI+facing)

func _process(delta):
	if !is_driven or get_cars().is_empty():
		linear_velocity = Vector3.ZERO
		return
	var input = Person.read_direction()
	camera.turn(-TURN_SPEED*input.x*delta)
	# Sideways keys turn the view, because the aisle has no room for steps to the side
	var step = Vector2(0.3*input.x, input.y).rotated(-camera.yaw)*WALK_SPEED*delta
	var ends = get_range()
	behind = clamp(behind+step.y, ends.x, ends.y)
	var room = max(get_room(behind, RADIUS), 0.0)
	across = clamp(move_toward(across, clamp(across, -room, room), 0.1)+step.x, -max(room, abs(across)-0.1), max(room, abs(across)-0.1))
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
	for car in get_cars():
		for door in get_car_doors(car):
			for side in [ 1, -1 ]:
				for out in [ 0.7, 1.4 ]:
					places.append([ abs(door-behind)+0.01*places.size()+(0.0 if side in trains.open_sides else 1000.0), trains.global_transform*trains.floor_at(door)*Vector3(side*(0.5*Models.CARS[car.model][1]+out)*factor, 0.0, 0) ])
	places.sort_custom(func(a, b): return a[0] < b[0])
	return places.map(func(place): return global_transform.affine_inverse()*place[1])
