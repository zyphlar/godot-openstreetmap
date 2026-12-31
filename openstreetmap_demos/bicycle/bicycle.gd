extends RigidBody3D

# Stays upright by itself, leans into turns, turns on the spot, and rolls over curbs and stairs. The arrow keys pedal, brake and steer, and space brakes harder

const Models = preload("res://addons/openstreetmap/traffic_models.gd")
const FollowCamera = preload("res://openstreetmap_demos/car/follow_camera.gd")
const Rider = preload("res://openstreetmap_demos/bicycle/rider.gd")
const Paint = preload("res://addons/openstreetmap/materials/traffic.tres")

# These are in meters and seconds
const MAX_SPEED = 9.0
const WALKING_SPEED = 1.5
const ACCELERATION = 3.0
const BRAKING = 5.0
const HARD_BRAKING = 9.0
const ROLLING_BRAKE = 0.5
# Slow and standing bicycles turn this quickly, in radians per second
const TURN_SPEED = 2.6
# Fast bicycles turn in wider curves, in meters per second squared
const MAX_TURN_ACCELERATION = 6.0
const GRAVITY = 9.8
const WHEEL_PLACE = 0.51
# Leaning follows the controls this quickly
const RESPONSE = 8.0
const SOLID_LAYERS = 3
# One turn of the pedals takes this many meters
const PEDAL_STEP = 5.5
# Wheels climb edges up to this height in units, which is at least 9 inches up to a latitude of 55 degrees. Everything taller stops the bicycle
const STEP_HEIGHT = 0.4
# Wheels touch the ground at these places before and behind their hub
const TOUCH_PLACES = [ -0.28, -0.14, 0.0, 0.14, 0.28 ]
# The body rises and sinks to the height of its wheels at this rate
const CLIMB_RESPONSE = 14.0
const MAX_STEER = 0.65
# The player has shorter legs than the cyclists of the traffic
const SEAT = Vector3(0, 0.76, 0.2)

# The map shows this
var title = "Bicycle"
# The driver node sets these
var is_driven = false:
	set(value):
		is_driven = value
		if is_driven and ridden == null:
			add_moving_parts()
		parked.visible = !is_driven
		if ridden != null:
			ridden.visible = is_driven
			move_parts()
var map = null
var speed = 0.0
var pedals = 0.0
var roll = 0.0
var steer = 0.0
# All bicycles share these meshes. A parked one is a single mesh, and only the one that the player rides has moving parts
static var meshes = { "whole": Models.bicycle(Paint, SEAT), "frame": Models.bicycle_frame(Paint, SEAT), "fork": Models.bicycle_fork(Paint), "wheel": Models.bicycle_wheel(Paint), "crank": Models.bicycle_crank(Paint), "pedal": Models.bicycle_pedal(Paint) }
# Everything below this node looks towards -Z
var model = Node3D.new()
var parked = null
var ridden = null
var parts = { }
var rider = null
var look = Color(0, randi()%16, randi()%16, randi()%4)

# The shader of the traffic reads its tints from the instance
func make_part(mesh: Mesh, parent: Node3D) -> MultiMeshInstance3D:
	var node = MultiMeshInstance3D.new()
	node.multimesh = MultiMesh.new()
	node.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	node.multimesh.use_custom_data = true
	node.multimesh.use_colors = true
	node.multimesh.mesh = mesh
	node.multimesh.instance_count = 1
	node.multimesh.set_instance_transform(0, Transform3D.IDENTITY)
	node.multimesh.set_instance_color(0, Color.WHITE)
	node.multimesh.set_instance_custom_data(0, look)
	parent.add_child(node)
	return node

func _ready():
	# Parked bicycles stand too close together to steer around them
	for other in get_tree().get_nodes_in_group("bicycles"):
		if other != self:
			add_collision_exception_with(other)

func _init():
	mass = 90.0
	collision_mask = SOLID_LAYERS
	for group in [ "vehicles", "bicycles", "traffic_obstacles" ]:
		add_to_group(group)
	physics_material_override = PhysicsMaterial.new()
	physics_material_override.friction = 0.0
	# Rays carry the bicycle, and its shapes only meet what the wheels can't climb
	for z in [ -0.62, 0.62 ]:
		var wheel = SphereShape3D.new()
		wheel.radius = 0.2
		add_shape(wheel, Vector3(0, STEP_HEIGHT+0.2, z))
	var body = BoxShape3D.new()
	body.size = Vector3(0.45, 1.0, 1.0)
	add_shape(body, Vector3(0, STEP_HEIGHT+0.55, 0))
	model.rotation.y = PI
	add_child(model)
	parked = make_part(meshes.whole, model)
	# People see the way ahead above the head of the rider
	var camera = FollowCamera.add_to(self, Vector3(0, 1.95, 0), 4.6, 1.5)
	camera.near = 0.1
	camera.min_height = 0.9
	camera.swing_speed = 4.5

func add_shape(shape: Shape3D, at: Vector3):
	var node = CollisionShape3D.new()
	node.shape = shape
	node.position = at
	add_child(node)

func can_leave() -> bool:
	return linear_velocity.length() < 2.5

func get_doors() -> Array:
	return [ Vector3(-0.9, 0.5, 0), Vector3(0.9, 0.5, 0), Vector3(0, 0.5, -1.6), Vector3(0, 0.5, 1.6) ]

# Most bicycles stay parked, and only those that somebody rides need these nodes
func add_moving_parts():
	ridden = Node3D.new()
	model.add_child(ridden)
	make_part(meshes.frame, ridden)
	parts.fork = make_part(meshes.fork, ridden)
	parts.front = make_part(meshes.wheel, parts.fork)
	parts.front.position = Models.FRONT_WHEEL
	parts.back = make_part(meshes.wheel, ridden)
	parts.back.position = Models.BACK_WHEEL
	parts.crank = make_part(meshes.crank, ridden)
	parts.crank.position = Models.CRANK
	for side in [ "left", "right" ]:
		parts[side] = make_part(meshes.pedal, ridden)
	rider = Rider.new()
	ridden.add_child(rider)

# Call this in physics frames, because the engine smooths the movements between those
func move_parts():
	for part in [ parts.front, parts.back ]:
		part.rotation.x = -roll
	# The fork turns around the line from the handlebar to the front wheel
	var axis = (Models.HEAD+Vector3(0, 0.12, 0.03)-Models.FRONT_WHEEL).normalized()
	var turn = Basis(axis, steer)
	parts.fork.transform = Transform3D(turn, Models.HEAD-turn*Models.HEAD)
	parts.crank.rotation.x = -TAU*pedals
	for side in [ -1.0, 1.0 ]:
		parts["left" if side < 0 else "right"].position = Models.CRANK+parts.crank.basis*Vector3(0.12*side, 0, -Models.PEDAL_RADIUS*side)
	rider.pose(SEAT, [ parts.left.position, parts.right.position ], [ -1, 1 ].map(func(side): return parts.fork.transform*(Models.GRIP*Vector3(0.9*side, 1, 1))))

# Returns how high the ground carries a wheel, or null in the air. Wheels touch edges before their hub gets there
func ground_below(place: Vector3, ahead: Vector3):
	var space = get_world_3d().direct_space_state
	var best = null
	for distance in TOUCH_PLACES:
		var from = place+distance*ahead
		var ray = PhysicsRayQueryParameters3D.create(from+Vector3(0, 0.6, 0), from+0.5*Vector3.DOWN, SOLID_LAYERS, [ get_rid() ])
		var hit = space.intersect_ray(ray)
		if hit.is_empty() or hit.position.y > place.y+STEP_HEIGHT:
			continue
		var height = hit.position.y-Models.WHEEL_RADIUS+sqrt(Models.WHEEL_RADIUS*Models.WHEEL_RADIUS-distance*distance)
		if best == null or height > best:
			best = height
	return best

func _physics_process(delta):
	if freeze:
		speed = 0.0
		return
	var scale_factor = osm.units_per_meter(int(map.reference_position.y)) if map != null else 1.0
	var drive = Input.get_axis("ui_down", "ui_up") if is_driven else 0.0
	var turn = Input.get_axis("ui_right", "ui_left") if is_driven else 0.0
	var brake = Input.get_action_strength("ui_select") if is_driven else 1.0
	var yaw = atan2(global_basis.z.x, global_basis.z.z)
	var ahead = Vector3(sin(yaw), 0, cos(yaw))
	# Walls and cars take the speed away
	var ridden_speed = linear_velocity.dot(ahead)
	if abs(ridden_speed) < 0.5*abs(speed)-0.5:
		speed = ridden_speed
	if brake > 0:
		speed = move_toward(speed, 0.0, HARD_BRAKING*brake*delta)
	elif drive > 0:
		speed = move_toward(speed, MAX_SPEED*scale_factor, ACCELERATION*drive*delta)
	elif drive < 0:
		speed = move_toward(speed, -WALKING_SPEED, (BRAKING if speed > 0 else ACCELERATION)*-drive*delta)
	else:
		speed = move_toward(speed, 0.0, ROLLING_BRAKE*delta)
	var slope = WHEEL_PLACE*global_basis.z
	var front = ground_below(global_position+slope, ahead)
	var back = ground_below(global_position-slope, ahead)
	var pitch = 0.0
	if front != null and back != null:
		pitch = clamp(atan2(front-back, 2.0*WHEEL_PLACE), -0.6, 0.6)
		var wanted = speed*(ahead*cos(pitch)+Vector3.UP*sin(pitch))
		var gap = 0.5*(front+back)-global_position.y
		wanted.y += clamp(CLIMB_RESPONSE*gap, -6.0, 6.0)
		# Drops take as long as a fall
		if gap < -0.05:
			wanted.y = max(wanted.y, linear_velocity.y)
		linear_velocity = wanted
	else:
		linear_velocity = Vector3(speed*ahead.x, linear_velocity.y, speed*ahead.z)
	# Steering works the other way around on the way back
	var side = clamp(1.0+4.0*speed, -1.0, 1.0)
	var turning = turn*side*min(TURN_SPEED, MAX_TURN_ACCELERATION/max(abs(speed), 0.1))
	var lean = -atan(speed*turning/GRAVITY)
	var wanted_basis = Basis(Vector3.UP, yaw+turning/RESPONSE)*Basis(Vector3.RIGHT, -pitch)*Basis(Vector3.BACK, lean)
	var change = (wanted_basis*global_basis.orthonormalized().inverse()).get_rotation_quaternion()
	if change.w < 0:
		change = -change
	angular_velocity = RESPONSE*change.get_angle()*change.get_axis() if change.get_angle() > 0.001 else Vector3.ZERO
	# Fast bicycles only turn their handlebar a little
	steer = lerp(steer, turn*MAX_STEER/(1.0+0.12*speed*speed), min(10.0*delta, 1.0))
	roll = fposmod(roll+speed*delta/Models.WHEEL_RADIUS, TAU)
	if drive > 0:
		pedals = fposmod(pedals+speed*delta/PEDAL_STEP, 1.0)
	if is_driven:
		move_parts()
	if is_driven and map != null:
		map.set_center(Vector2(position.x, position.z))
