
extends Camera3D

# Follows its target at some distance, and turns around it with the mouse, a finger or the right stick

var collision_exception=[]
@export var min_distance=0.5
@export var max_distance=4.0
@export var angle_v_adjust=0.0
@export var autoturn_ray_aperture=25
@export var autoturn_speed=50
# Moves the camera closer when something stands between it and its target
@export var stops_at_walls=false
@export var max_height = 2.0
var min_height = 0
# How quickly the camera gets behind a vehicle that turns, for small ones that turn on the spot. Zero lets the vehicle drag it along
var swing_speed = 0.0
# People on foot keep looking where the player turns the camera, and vehicles look ahead again after a while
@export var keeps_look=false
# Radians for every unit that a finger or the mouse moves, and for every second of a gamepad stick
const DRAG_SPEED = 0.005
const STICK_SPEED = 2.2
const STICK_DEAD_ZONE = 0.15
const LOOK_SECONDS = 2.0
# How low and high the camera gets around its target in radians, and how far it tilts up below that
const MIN_ELEVATION = -0.05
const MAX_ELEVATION = 1.3
const MAX_TILT = 0.9

# Where the camera would be without free look
var chase = null
# Farther movements in one frame take the target to another place
const JUMP = 5.0
var last_target = Vector3.ZERO
# Turn and height that the player added by dragging
var look = Vector2.ZERO
var idle_time = 0.0
var is_dragging = false
# The last position of every finger, and of the mouse
var drag_places = { }
const MOUSE = -1

# Adds a camera to a vehicle that a script builds. It looks at a point above the vehicle, and size is the distance to it
static func add_to(vehicle: Node3D, point: Vector3, size: float, height: float) -> Camera3D:
	var base = Node3D.new()
	base.name = "cambase"
	base.position = point
	vehicle.add_child(base)
	var camera = Camera3D.new()
	camera.set_script(load("res://openstreetmap_demos/car/follow_camera.gd"))
	camera.name = "Camera"
	camera.position = Vector3(0, 0.6*height, -size)
	camera.fov = 60.0
	camera.far = 6000.0
	camera.min_distance = 0.6*size
	camera.max_distance = 1.1*size
	camera.max_height = height
	base.add_child(camera)
	return camera

func _physics_process(dt):
	var target  = get_parent().get_global_transform().origin
	var is_new = chase == null or target.distance_to(last_target) > JUMP
	var pos = get_start() if is_new else chase
	last_target = target
	var up = Vector3(0,1,0)

	var delta = pos - target
	if swing_speed > 0.0:
		var ahead = get_parent().global_basis.z
		var turn = angle_difference(atan2(delta.x, delta.z), atan2(-ahead.x, -ahead.z))
		delta = delta.rotated(Vector3.UP, turn*(1.0-exp(-swing_speed*dt)))

	if (delta.length() < min_distance):
		delta = delta.normalized() * min_distance
	elif (delta.length() > max_distance):
		delta = delta.normalized() * max_distance

	#check upper and lower height
	if ( delta.y > max_height):
		delta.y = max_height
	if ( delta.y < min_height):
		delta.y = min_height

	pos = target + delta
	chase = pos
	update_look(dt)
	var tilt = 0.0
	if look != Vector2.ZERO:
		var flat = Vector2(delta.x, delta.z)
		var elevation = atan2(delta.y, flat.length())
		# Dragging past the end must not add up
		look.y = clamp(look.y, MIN_ELEVATION-MAX_TILT-elevation, MAX_ELEVATION-elevation)
		elevation += look.y
		tilt = clamp(MIN_ELEVATION-elevation, 0.0, MAX_TILT)
		elevation = clamp(elevation, MIN_ELEVATION, MAX_ELEVATION)
		var side = flat.normalized().rotated(-look.x)
		pos = target+delta.length()*Vector3(side.x*cos(elevation), sin(elevation), side.y*cos(elevation))
	# Hills must not cover the camera
	var map = get_tree().current_scene.get_node_or_null("Map") if get_tree().current_scene != null else null
	if map != null and osm.terrain and target.y > map.ground_at(Vector2(target.x, target.z))-0.3:
		pos.y = max(pos.y, map.ground_at(Vector2(pos.x, pos.z))+0.7)

	if stops_at_walls:
		var ray = PhysicsRayQueryParameters3D.create(target, pos, 1, collision_exception)
		var hit = get_world_3d().direct_space_state.intersect_ray(ray)
		if !hit.is_empty() and hit.position.distance_to(target) > 0.3:
			pos = target.lerp(hit.position, 0.9)

	look_at_from_position(pos,target,up)
	rotate_object_local(Vector3.RIGHT, tilt)

	# TODO: turn a little up or down
	var t = get_transform()
	t.basis = Basis(t.basis[0], deg_to_rad(angle_v_adjust)) * t.basis
	set_transform(t)

# Fingers that started on a button or stick never get here
func _unhandled_input(event):
	if !current:
		return
	if event is InputEventMouseButton and event.button_index in [ MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT ]:
		is_dragging = event.pressed and event.device != InputEvent.DEVICE_ID_EMULATION
		drag_places[MOUSE] = event.position
	elif event is InputEventScreenTouch:
		drag_places[event.index] = event.position
	elif event is InputEventScreenDrag:
		drag(event.index, event.position)
	elif event is InputEventMouseMotion and is_dragging:
		drag(MOUSE, event.position)

# Browsers report movements in other units than positions
func drag(pointer: int, place: Vector2):
	add_look(DRAG_SPEED*(place-drag_places.get(pointer, place)))
	drag_places[pointer] = place

func add_look(change: Vector2):
	idle_time = 0.0
	look.x = wrapf(look.x-change.x, -PI, PI)
	look.y += change.y

func update_look(dt):
	var stick = Vector2(Input.get_joy_axis(0, JOY_AXIS_RIGHT_X), Input.get_joy_axis(0, JOY_AXIS_RIGHT_Y))
	if current and stick.length() > STICK_DEAD_ZONE:
		add_look(STICK_SPEED*dt*stick)
	idle_time += dt
	if keeps_look:
		# The camera follows from its new side
		var offset = chase-(get_parent().global_position)
		chase = get_parent().global_position+offset.rotated(Vector3.UP, look.x)
		look.x = 0.0
	elif idle_time > LOOK_SECONDS and !is_dragging and get_speed() > 1.0:
		look = look.lerp(Vector2.ZERO, 1.0-exp(-3.0*dt))
		if look.length() < 0.01:
			look = Vector2.ZERO

# Returns the place where the camera begins, which is behind the target unless the scene already moved the camera there
func get_start() -> Vector3:
	var target = get_parent().global_position
	var distance = global_position.distance_to(target)
	if distance > 0.5*max_distance and distance < 2.0*max_distance:
		return global_position
	var ahead = get_parent().global_basis.z
	return target-max_distance*Vector3(ahead.x, 0, ahead.z).normalized()+Vector3(0, 0.5*max_height, 0)

# Call this after moving the camera to another place
func start_over():
	chase = null
	look = Vector2.ZERO
	is_dragging = false

func get_speed() -> float:
	var body = get_parent().get_parent()
	return body.linear_velocity.length() if "linear_velocity" in body else 0.0

func _ready():
	var node = self
	while node != null:
		if node is CollisionObject3D:
			collision_exception.append(node.get_rid())
			break
		else:
			node = node.get_parent()
	set_as_top_level(true)
