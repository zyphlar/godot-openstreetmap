extends RigidBody3D

# Lets the player ride in the trains that run on their own. driver.gd adds one, and it's within reach while a train waits at a station

const FollowCamera = preload("res://openstreetmap_demos/car/follow_camera.gd")
const Trains = preload("res://addons/openstreetmap/trains.gd")

var map
var is_driven = false
var trains = null
# The car that the player gets into
var car = null

func _init():
	gravity_scale = 0.0
	collision_layer = 0
	collision_mask = 0
	freeze = true
	process_mode = Node.PROCESS_MODE_DISABLED
	# The camera stays above the roofs of the other cars
	FollowCamera.add_to(self, Vector3(0, 4.0, 0), 15.0, 3.5).min_height = 3.0

# Returns the distance to the closest open car, and a far one while no train waits
func get_distance(point: Vector3) -> float:
	trains = get_tree().get_first_node_in_group(Trains.SCHEDULED)
	var best = INF
	if trains == null or !trains.is_boarding():
		return best
	for other in trains.cars:
		if !(other.model in Trains.PASSENGER_CARS) or !other.get("is_visible", false):
			continue
		var frame = trains.global_transform*other.place
		var local = frame.orthonormalized().affine_inverse()*point
		var distance = Vector3(max(abs(local.x)-2.0, 0.0), 0.0, max(abs(local.z)-0.5*other.size, 0.0)).length()
		if distance < best and abs(local.y) < 6.0:
			best = distance
			car = other
	if best < INF:
		trains.seat = self
		follow_car()
	return best

func follow_car():
	global_transform = (trains.global_transform*car.place).orthonormalized()

func _physics_process(_delta):
	if is_driven and is_instance_valid(trains) and car in trains.cars and car.get("is_visible", false):
		follow_car()
		linear_velocity = trains.speed*trains.get_direction()
		map.set_center(Vector2(position.x, position.z))
	else:
		linear_velocity = Vector3.ZERO

func can_leave() -> bool:
	return !is_instance_valid(trains) or trains.speed < 0.5

func get_doors() -> Array:
	var result = [ ]
	for along in [ 0.0, 5.0, -5.0, 10.0, -10.0 ]:
		for side in [ 3.6, -3.6, 4.6, -4.6 ]:
			result.append(Vector3(side, 1.0, along))
	return result
