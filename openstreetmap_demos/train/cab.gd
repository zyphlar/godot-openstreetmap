extends AnimatableBody3D

# The player at the controls of a train or tram that runs on its own, with the same keys as train.gd. driver.gd adds one, and the train goes on by itself after the player leaves

const Trains = preload("res://addons/openstreetmap/trains.gd")
const Models = preload("res://addons/openstreetmap/train_models.gd")
const FollowCamera = preload("res://openstreetmap_demos/car/follow_camera.gd")
const Train = preload("res://openstreetmap_demos/train/train.gd")

# People get in this close to the end of a train, in meters, and anywhere along a locomotive
const CAB_LENGTH = 3.5
# Passengers reach the controls from this close to the end of the aisle, in units
const INSIDE_REACH = 0.6
# Trams are smaller than trains, and the camera gets closer to them
const TRAM_VIEW = 0.7
const DOOR_SPEED = 1.0
# The camera stays this far below roofs and above the train, in units, and gets this much closer where the roof is low
const ROOF_SPACE = 0.7
const MIN_VIEW_HEIGHT = 0.9
const CLOSE_VIEW = 0.4
const VIEW_SPEED = 14.0

# The driver node reads and sets these, like those of a physics body
var is_driven = false:
	set(value):
		if is_driven == value:
			return
		is_driven = value
		if value:
			take_over()
		elif is_instance_valid(trains):
			trains.drive_alone()
var freeze = true
var linear_velocity = Vector3.ZERO
var angular_velocity = Vector3.ZERO
var map
var trains = null
# The node that walks through the train
var passenger = null
# Offers this text to people beside it
var entry = "Drive"
# The player is at the other end, which becomes the front
var is_at_back = false
# The train reads these, and the throttle goes from -1 to 1
var throttle = 0.0
var is_blowing = false
var camera = null
# Size of the view without a roof, and the height of the camera above the train now and as it should be
var view = 1.0
var view_height = 0.0
var wanted_height = 0.0

func _init():
	sync_to_physics = false
	collision_layer = 0
	collision_mask = 0
	process_mode = Node.PROCESS_MODE_DISABLED
	# Trains have to move first in each frame
	process_priority = 10
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	camera = FollowCamera.add_to(self, Vector3.ZERO, Train.VIEW_DISTANCE, Train.VIEW_HEIGHT)
	camera.near = 0.5
	camera.swing_speed = 2.0

func _ready():
	# The camera moves in the same frames as the train
	camera.set_physics_process(false)

func get_scale_factor() -> float:
	return osm.units_per_meter(int(trains.map.y))

func find_trains() -> bool:
	trains = get_tree().get_first_node_in_group(Trains.SCHEDULED)
	return trains != null and trains.route != null and !trains.cars.is_empty()

# Tells whether an end of the train has controls. The front always does, and the back only with a cab of its own
func has_controls(at_back: bool) -> bool:
	var car = trains.cars[-1 if at_back else 0]
	return car.get("is_visible", false) and (!at_back or car.model in [ "tram", "locomotive" ])

# Returns the distance to the closest controls, and a far one while the train moves
func get_distance(point: Vector3) -> float:
	var best = INF
	if !find_trains() or abs(trains.speed) > DOOR_SPEED:
		return best
	for at_back in [ false, true ]:
		if !has_controls(at_back):
			continue
		var car = trains.cars[-1 if at_back else 0]
		var local = (trains.global_transform*get_frame(car, at_back)).affine_inverse()*point
		var reach = car.size if car.model == "locomotive" else CAB_LENGTH*get_scale_factor()
		# Counts as a bit closer than the seats in the same car
		var distance = Vector3(max(abs(local.x)-2.0, 0.0), 0.0, max(local.z-0.5*car.size, 0.5*car.size-reach-local.z, 0.0)).length()-0.01
		if distance < best and abs(local.y) < 6.0:
			best = distance
			is_at_back = at_back
	if best < INF:
		stand(is_at_back)
	return best

# Tells whether a passenger at a distance behind the nose stands at the controls
func is_within_reach(behind: float) -> bool:
	if !find_trains() or passenger.get_cars().is_empty():
		return false
	var ends = passenger.get_range()
	if behind < ends.x+INSIDE_REACH and has_controls(false):
		is_at_back = false
	elif behind > ends.y-INSIDE_REACH and has_controls(true) and abs(trains.speed) < 0.1:
		is_at_back = true
	else:
		return false
	stand(is_at_back)
	return true

# Returns the middle of a car on the rails, with Z towards an end of the train
func get_frame(car: Dictionary, at_back: bool = false) -> Transform3D:
	var frame = car.place.orthonormalized()
	return frame if car.is_flipped != at_back else frame.rotated_local(Vector3.UP, PI)

func stand(at_back: bool = false):
	global_transform = trains.global_transform*get_frame(trains.cars[-1 if at_back else 0], at_back)

func take_over():
	if is_at_back:
		trains.turn_back()
		is_at_back = false
	trains.driver = self
	throttle = 0.0
	var car = Models.CARS[trains.cars[0].model]
	view = get_scale_factor()*(TRAM_VIEW if trains.cars[0].model == "tram" else 1.0)
	camera.get_parent().position.y = car[2]*get_scale_factor()
	stand()
	view_height = find_view_height(-global_basis.z)
	wanted_height = view_height
	place_camera()

# Returns how high the camera can be above the train without a roof in between, for a direction from the train to the camera
func find_view_height(away: Vector3) -> float:
	var result = Train.VIEW_HEIGHT*view
	var space = get_world_3d().direct_space_state
	var top = camera.get_parent().global_position
	for part in [ 0.0, 0.25, 0.5, 0.75, 1.0 ]:
		var from = top+part*Train.VIEW_DISTANCE*view*Vector3(away.x, 0, away.z).normalized()+0.2*Vector3.UP
		var hit = space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from+(result+ROOF_SPACE)*Vector3.UP, 3))
		if !hit.is_empty():
			result = min(result, max(hit.position.y-top.y-ROOF_SPACE, MIN_VIEW_HEIGHT))
	return result

func place_camera():
	var size = Train.VIEW_DISTANCE*view*lerp(CLOSE_VIEW, 1.0, clamp(view_height/(Train.VIEW_HEIGHT*view), 0.0, 1.0))
	camera.min_distance = 0.6*size
	camera.max_distance = 1.1*size
	camera.max_height = view_height
	camera.min_height = 0.85*view_height

# The touch controls show a horn for vehicles with this. Side is 1 for left
func choose_track(side: int):
	trains.choose_track(side)

func _process(delta):
	if !is_driven or !is_instance_valid(trains) or trains.route == null:
		linear_velocity = Vector3.ZERO
		return
	throttle = Input.get_axis("ui_down", "ui_up")
	is_blowing = Input.is_action_pressed("ui_select")
	if Input.is_action_just_pressed("ui_left"):
		choose_track(1)
	elif Input.is_action_just_pressed("ui_right"):
		choose_track(-1)
	if trains.cars[0].has("place"):
		stand()
	linear_velocity = trains.speed*trains.get_direction()
	if Engine.get_process_frames()%6 == 0:
		wanted_height = find_view_height(camera.global_position-global_position)
	view_height = move_toward(view_height, wanted_height, VIEW_SPEED*delta)
	place_camera()
	camera._physics_process(delta)

func _physics_process(_delta):
	if is_driven:
		map.set_center(Vector2(position.x, position.z))

func can_leave() -> bool:
	return !is_instance_valid(trains) or abs(trains.speed) < DOOR_SPEED

func get_offer() -> String:
	return "Get out" if can_leave() else "Stop driving" if trains.carries_people() else ""

# Returns the passenger of a moving train, because nobody gets out of that
func get_next():
	return null if can_leave() else get_inside()

# Lets the player walk through the train, for places without a floor beside it
func get_inside():
	if !is_instance_valid(trains):
		return null
	passenger.trains = trains
	if passenger.get_cars().is_empty():
		return null
	passenger.stand_in_front(trains)
	return passenger

# The HUD shows these lines
func get_notice() -> Array:
	return trains.get_driver_notice() if is_instance_valid(trains) and trains.route != null else [ ]

# Lists places beside the front, and those on a platform come first
func get_doors() -> Array:
	var factor = get_scale_factor()
	var car = trains.cars[0]
	var places = [ ]
	# Z points to the front here, which puts the right side at negative X
	for side in [ 1, -1 ] if trains.open_sides == [ 1 ] else [ -1, 1 ]:
		for out in [ 0.8, 1.5 ]:
			for back in [ 1.5, 4.0, 0.5*car.size/factor, 0.9*car.size/factor ]:
				places.append(Vector3(-side*(0.5*Models.CARS[car.model][1]+out)*factor, 0.5, 0.5*car.size-back*factor))
	return places
