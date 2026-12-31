extends "res://openstreetmap_demos/car/follow_camera.gd"

# Looks over the shoulder of a passenger, and stays inside of the train. passenger.gd calls follow in each frame

# These are in units and radians
const DISTANCE = 3.0
const EYE_HEIGHT = 1.45
const SITTING_HEIGHT = 1.5
# Lowest place above the floor of the train, for people on the stairs
const LOWEST = 0.9
const WALL_SPACE = 0.22
# The person disappears when the camera gets closer than this
const CLOSEST = 0.75

# Zero looks to the front of the train
var yaw = 0.0
var pitch = 0.2
var side = 0.0

func _init():
	fov = 70.0
	near = 0.08
	far = 6000.0

func _physics_process(_delta):
	pass

func look_forward(angle: float, angle_down: float = 0.2):
	yaw = angle
	pitch = angle_down
	side = 0.0
	look = Vector2.ZERO

func turn(angle: float):
	yaw = wrapf(yaw+angle, -PI, PI)

func follow(passenger, delta: float):
	var stick = Vector2(Input.get_joy_axis(0, JOY_AXIS_RIGHT_X), Input.get_joy_axis(0, JOY_AXIS_RIGHT_Y))
	if current and stick.length() > STICK_DEAD_ZONE:
		add_look(STICK_SPEED*delta*stick)
	turn(look.x)
	pitch = clamp(pitch+look.y, -0.6, 0.9)
	look = Vector2.ZERO
	var trains = passenger.trains
	var frame = trains.global_transform*trains.floor_at(passenger.behind)
	var eye = Vector3(passenger.across, (SITTING_HEIGHT if passenger.bench != null else EYE_HEIGHT)-passenger.get_descent(), 0)
	var ahead = Vector3(-sin(yaw)*cos(pitch), -sin(pitch), -cos(yaw)*cos(pitch))
	# Moves closer to the person until it fits between the walls
	var ends = passenger.get_range()
	var reach = DISTANCE
	for i in range(12):
		var place = eye-reach*ahead
		var room = passenger.get_room(passenger.behind+place.z, WALL_SPACE, true)
		var is_inside = passenger.behind+place.z > ends.x-0.2 and passenger.behind+place.z < ends.y+0.2
		if is_inside and abs(place.x) < room and place.y > 0.3 and place.y < passenger.get_height()-0.15:
			break
		reach *= 0.85
	side = lerp(side, reach, 1.0-exp(-(20.0 if reach < side else 6.0)*delta))
	var place = eye-side*ahead
	# People on the stairs have the whole platform behind them
	var descent = passenger.get_descent()
	var is_outside = descent > 0.0 and -ahead.x*signf(passenger.across) > 0.3
	if is_outside:
		place = eye-DISTANCE*ahead
	elif descent > 0.0:
		place.y = max(place.y, LOWEST)
	# Bends with the train when the camera is in the next car
	var floor_frame = trains.global_transform*trains.floor_at(passenger.behind+place.z)
	if !is_outside:
		place.x = clamp(place.x, -passenger.get_room(passenger.behind+place.z, WALL_SPACE, true), passenger.get_room(passenger.behind+place.z, WALL_SPACE, true))
	global_position = floor_frame*Vector3(place.x, place.y, 0)
	look_at(global_position+frame.basis*ahead)
	passenger.model.visible = side > CLOSEST or is_outside
