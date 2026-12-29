extends RigidBody3D

# Stays upright by itself, leans into turns, and rolls over curbs. The arrow keys pedal, brake and steer, and space brakes harder

const Models = preload("res://addons/openstreetmap/traffic_models.gd")
const FollowCamera = preload("res://openstreetmap_demos/car/follow_camera.gd")
const Paint = preload("res://addons/openstreetmap/materials/traffic.tres")

# These are in meters and seconds
const MAX_SPEED = 9.0
const WALKING_SPEED = 1.5
const ACCELERATION = 3.0
const BRAKING = 5.0
const HARD_BRAKING = 9.0
const ROLLING_BRAKE = 0.5
const TURN_SPEED = 1.7
# Fast bicycles turn in wider curves, in meters per second squared
const MAX_TURN_ACCELERATION = 6.0
const GRAVITY = 9.8
const WHEEL_RADIUS = 0.34
const WHEEL_PLACE = 0.51
# Leaning follows the controls this quickly
const RESPONSE = 8.0
const SOLID_LAYERS = 3
# One turn of the pedals takes this many meters
const PEDAL_STEP = 5.5

# The map shows this
var title = "Bicycle"
# The driver node sets these
var is_driven = false
var map = null
var speed = 0.0
var pedals = 0.0
# All bicycles share both meshes
static var meshes = [ Models.bicycle(Paint), Models.cyclist(Paint) ]
var empty = make_model(meshes[0])
var ridden = make_model(meshes[1])
var look = Color(0, randi()%16, randi()%16, randi()%4)

# The shader of the traffic reads its tints and the pedals from the instance
func make_model(mesh: Mesh) -> MultiMeshInstance3D:
	var node = MultiMeshInstance3D.new()
	node.multimesh = MultiMesh.new()
	node.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	node.multimesh.use_custom_data = true
	node.multimesh.use_colors = true
	node.multimesh.mesh = mesh
	node.multimesh.instance_count = 1
	node.multimesh.set_instance_transform(0, Transform3D.IDENTITY)
	node.multimesh.set_instance_color(0, Color.WHITE)
	node.rotation.y = PI
	add_child(node)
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
	for z in [ -WHEEL_PLACE, WHEEL_PLACE ]:
		var wheel = SphereShape3D.new()
		wheel.radius = WHEEL_RADIUS
		add_shape(wheel, Vector3(0, WHEEL_RADIUS, z))
	var body = BoxShape3D.new()
	body.size = Vector3(0.45, 0.9, 1.0)
	add_shape(body, Vector3(0, 1.0, 0))
	FollowCamera.add_to(self, Vector3(0, 1.4, 0), 5.0, 1.8).near = 0.1
	show_rider()

func add_shape(shape: Shape3D, at: Vector3):
	var node = CollisionShape3D.new()
	node.shape = shape
	node.position = at
	add_child(node)

func can_leave() -> bool:
	return linear_velocity.length() < 2.5

func get_doors() -> Array:
	return [ Vector3(-0.9, 0.5, 0), Vector3(0.9, 0.5, 0), Vector3(0, 0.5, -1.6), Vector3(0, 0.5, 1.6) ]

func show_rider():
	empty.visible = !is_driven
	ridden.visible = is_driven
	look.r = pedals
	for model in [ empty, ridden ]:
		model.multimesh.set_instance_custom_data(0, look)

func _process(_delta):
	if ridden.visible != is_driven or is_driven:
		show_rider()

# Returns the height of the ground below a wheel, or null in the air
func ground_below(place: Vector3):
	var ray = PhysicsRayQueryParameters3D.create(place+Vector3(0, 0.6, 0), place+0.5*Vector3.DOWN, SOLID_LAYERS, [ get_rid() ])
	var hit = get_world_3d().direct_space_state.intersect_ray(ray)
	return null if hit.is_empty() else hit.position.y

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
	var front = ground_below(global_position+WHEEL_PLACE*ahead)
	var back = ground_below(global_position-WHEEL_PLACE*ahead)
	var pitch = 0.0
	if front != null and back != null:
		pitch = clamp(atan2(front-back, 2.0*WHEEL_PLACE), -0.6, 0.6)
		var wanted = speed*(ahead*cos(pitch)+Vector3.UP*sin(pitch))
		wanted.y = min(wanted.y-0.6, linear_velocity.y+0.5) if speed == 0 else wanted.y-0.6
		linear_velocity = wanted
	else:
		linear_velocity = Vector3(speed*ahead.x, linear_velocity.y, speed*ahead.z)
	var turning = turn*min(TURN_SPEED, MAX_TURN_ACCELERATION/max(abs(speed), 0.1))*clamp(speed/1.5, -1.0, 1.0)
	var lean = -atan(speed*turning/GRAVITY)
	var wanted_basis = Basis(Vector3.UP, yaw+turning/RESPONSE)*Basis(Vector3.RIGHT, -pitch)*Basis(Vector3.BACK, lean)
	var change = (wanted_basis*global_basis.orthonormalized().inverse()).get_rotation_quaternion()
	if change.w < 0:
		change = -change
	angular_velocity = RESPONSE*change.get_angle()*change.get_axis() if change.get_angle() > 0.001 else Vector3.ZERO
	if drive > 0:
		pedals = fposmod(pedals+speed*delta/PEDAL_STEP, 1.0)
	if is_driven and map != null:
		map.set_center(Vector2(position.x, position.z))
