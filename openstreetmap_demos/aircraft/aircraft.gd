extends RigidBody3D

# What the helicopter and the biplane share. The arrow keys steer and set the speed, and climb and descend change the height

const Models = preload("res://openstreetmap_demos/aircraft/aircraft_models.gd")
const FollowCamera = preload("res://openstreetmap_demos/car/follow_camera.gd")

const Sounds = preload("res://openstreetmap_demos/aircraft/aircraft_sounds.gd")

const MAX_HEIGHT = 900.0
# Leaning and turning follow the controls this quickly
const RESPONSE = 4.0
# Nobody gets out higher than this above the ground
const EXIT_HEIGHT = 1.5
# Aircraft may land on roofs, which have a layer of their own
const SOLID_LAYERS = 3

# The map shows this
var title = ""
# The driver node sets these
var is_driven = false
var map = null
# Speed of the rotor or propeller, from 0 to 1
var spin = 0.0
# Moving parts, with their axis
var blades = { }

func add_model(mesh: Mesh, at = Vector3.ZERO) -> MeshInstance3D:
	var node = MeshInstance3D.new()
	node.mesh = mesh
	node.position = at
	add_child(node)
	return node

func add_sound(stream: AudioStream):
	var player = AudioStreamPlayer.new()
	player.set_script(Sounds)
	player.stream = stream
	add_child(player)

func add_shape(size: Vector3, at: Vector3):
	var node = CollisionShape3D.new()
	node.shape = BoxShape3D.new()
	node.shape.size = size
	node.position = at
	add_child(node)

func _init():
	mass = 100.0
	collision_mask = SOLID_LAYERS
	add_to_group("vehicles")
	add_to_group("traffic_obstacles")
	physics_material_override = PhysicsMaterial.new()
	physics_material_override.friction = 0.6
	var base = Node3D.new()
	base.name = "cambase"
	base.position.y = 2.6
	add_child(base)
	var camera = Camera3D.new()
	camera.set_script(FollowCamera)
	camera.name = "Camera"
	camera.position = Vector3(0, 2.0, -11.0)
	camera.fov = 60.0
	camera.near = 0.5
	camera.far = 6000.0
	camera.min_distance = 7.0
	camera.max_distance = 12.0
	camera.max_height = 3.5
	base.add_child(camera)

func _process(delta):
	spin = move_toward(spin, float(is_driven), 0.5*delta)
	for blade in blades:
		blade.rotate_object_local(blades[blade], 30.0*spin*delta)

func can_leave() -> bool:
	return get_height() < EXIT_HEIGHT and linear_velocity.length() < 4.0

# Returns the distance from the wheels or skids to whatever is below, up to 50
func get_height() -> float:
	var ray = PhysicsRayQueryParameters3D.create(global_position+Vector3(0, 0.5, 0), global_position+50.0*Vector3.DOWN, SOLID_LAYERS, [ get_rid() ])
	var hit = get_world_3d().direct_space_state.intersect_ray(ray)
	return 50.0 if hit.is_empty() else max(global_position.y-hit.position.y, 0.0)

func get_climb() -> float:
	return Input.get_axis("descend", "climb")

# Turns towards a compass direction in the scene, with angles for the nose and the wings
func lean_towards(yaw: float, pitch: float, roll: float):
	var wanted = Basis(Vector3.UP, yaw)*Basis(Vector3.RIGHT, -pitch)*Basis(Vector3.BACK, roll)
	var turn = (wanted*global_basis.orthonormalized().inverse()).get_rotation_quaternion()
	if turn.w < 0:
		turn = -turn
	angular_velocity = RESPONSE*turn.get_angle()*turn.get_axis() if turn.get_angle() > 0.001 else Vector3.ZERO

func get_yaw() -> float:
	return atan2(global_basis.z.x, global_basis.z.z)

func follow_with_map():
	if map != null:
		map.set_center(Vector2(position.x, position.z))
