extends Node

# Decides what the player controls. The use_vehicle action gets out of a vehicle that stands still, and into the nearest one. People also walk in and out of trains
# Every node in the group of vehicles needs is_driven, map, a cambase/Camera, can_leave, and get_doors for the places beside it where people get out. Long ones also have get_distance, and those with get_offer and use do more than letting people out. The get_next of a vehicle returns another one that the action changes to, get_inside one for places without a way out, and entry is its text for people outside

signal changed

const Person = preload("res://openstreetmap_demos/person/person.tscn")
const Passenger = preload("res://openstreetmap_demos/train/passenger.gd")
const Cab = preload("res://openstreetmap_demos/train/cab.gd")
const VEHICLES = "vehicles"
# Distance to the middle of a vehicle that a person can get into
const REACH = 5.0
const PERSON_RADIUS = 0.35
const PERSON_HEIGHT = 1.7
# Parked vehicles stop moving below this speed, because the ground below them may disappear in the distance
const PARKED_SPEED = 0.1

# The vehicle or person that the player controls
var body = null
var passenger = null

@onready var scene = get_parent()

func _ready():
	control(scene.get_node("Car"))
	passenger = Passenger.new()
	var cab = Cab.new()
	passenger.cab = cab
	cab.passenger = passenger
	for vehicle in [ passenger, cab ]:
		vehicle.map = scene.get_node("Map")
		vehicle.add_to_group(VEHICLES)
		scene.add_child.call_deferred(vehicle)

func is_walking() -> bool:
	return body is CharacterBody3D

# Returns the nearest vehicle within reach of a walking person, or null
func find_vehicle():
	if !is_walking():
		return null
	var best = null
	var nearest = REACH
	for vehicle in get_tree().get_nodes_in_group(VEHICLES):
		var distance = vehicle.get_distance(body.global_position) if vehicle.has_method("get_distance") else vehicle.global_position.distance_to(body.global_position)
		if distance < nearest:
			nearest = distance
			best = vehicle
	return best

# Returns what the action would do right now, or an empty text
func get_offer() -> String:
	if is_walking():
		var vehicle = find_vehicle()
		return "" if vehicle == null else vehicle.entry if "entry" in vehicle else "Get in"
	if body != null and body.has_method("get_offer"):
		return body.get_offer()
	return "Get out" if body != null and body.can_leave() else ""

func _physics_process(_delta):
	if Input.is_action_just_pressed("use_vehicle"):
		if is_walking():
			var vehicle = find_vehicle()
			if vehicle != null:
				get_in(vehicle)
		elif get_offer() != "":
			var next = body.get_next() if body.has_method("get_next") else null
			if next != null:
				control(next)
			elif !(body.has_method("use") and body.use()):
				get_out()
	elif is_walking() and passenger.is_inside_tree() and passenger.walk_in(body):
		get_in(passenger)
	elif body == passenger and passenger.is_out:
		get_out()
	for vehicle in get_tree().get_nodes_in_group(VEHICLES):
		if !vehicle.is_driven and !vehicle.freeze and vehicle.linear_velocity.length() < PARKED_SPEED and vehicle.angular_velocity.length() < PARKED_SPEED:
			# Rotors and propellers come to a stop first
			if vehicle.get("spin") == null or vehicle.spin == 0.0:
				rest(vehicle)

# Parked vehicles stay solid and take no time
static func rest(vehicle):
	vehicle.freeze = true
	vehicle.disable_mode = CollisionObject3D.DISABLE_MODE_KEEP_ACTIVE
	vehicle.process_mode = Node.PROCESS_MODE_DISABLED

static func wake(vehicle):
	vehicle.freeze = false
	vehicle.process_mode = Node.PROCESS_MODE_INHERIT

func get_in(vehicle):
	var person = body
	control(vehicle)
	person.queue_free()

func get_out():
	var vehicle = body
	var place = find_exit(vehicle)
	if place == null:
		var inside = vehicle.get_inside() if vehicle.has_method("get_inside") else null
		if inside != null:
			control(inside)
		return
	var person = Person.instantiate()
	person.map = scene.map
	person.position = place
	person.rotation.y = vehicle.rotation.y
	scene.add_child(person)
	person.reset_physics_interpolation()
	control(person)

func control(next):
	var old_camera = get_viewport().get_camera_3d()
	if body != null and body.is_in_group(VEHICLES):
		body.is_driven = false
	body = next
	if next.is_in_group(VEHICLES):
		wake(next)
		next.is_driven = true
	var camera = next.get_node("cambase/Camera")
	if old_camera != null and old_camera != camera:
		camera.global_transform = old_camera.global_transform
		camera.start_over()
		camera.reset_physics_interpolation()
	camera.make_current()
	changed.emit()

# Looks for a floor beside the vehicle with enough room for a person
func find_exit(vehicle):
	var space = vehicle.get_world_3d().direct_space_state
	for door in vehicle.get_doors():
		var place = vehicle.global_transform*door
		var ray = PhysicsRayQueryParameters3D.create(place+Vector3.UP, place+4.0*Vector3.DOWN, 3)
		ray.hit_from_inside = true
		var hit = space.intersect_ray(ray)
		if hit.is_empty():
			continue
		var room = PhysicsShapeQueryParameters3D.new()
		room.shape = CapsuleShape3D.new()
		room.shape.radius = PERSON_RADIUS
		room.shape.height = PERSON_HEIGHT
		# Slopes reach a little into the space of the feet
		room.transform.origin = hit.position+Vector3(0, 0.5*PERSON_HEIGHT+0.25, 0)
		room.collision_mask = 3
		if space.intersect_shape(room, 1).is_empty():
			return hit.position+Vector3(0, 0.1, 0)
	return null
