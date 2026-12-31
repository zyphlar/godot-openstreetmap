extends RigidBody3D

# What the helicopter and the planes share. The arrow keys steer and set the speed, and climb and descend change the height

const Models = preload("res://openstreetmap_demos/aircraft/aircraft_models.gd")
const FollowCamera = preload("res://openstreetmap_demos/car/follow_camera.gd")

const Sounds = preload("res://openstreetmap_demos/aircraft/aircraft_sounds.gd")

# Leaning and turning follow the controls this quickly
const RESPONSE = 4.0
# Nobody gets out higher than this above the ground
const EXIT_HEIGHT = 1.5
# Aircraft may land on roofs, which have a layer of their own
const SOLID_LAYERS = 3
# The edges of a hull end this high, and its slope is this long
const HULL_RISE = 0.35
const HULL_SLOPE = 0.9

# The map shows this
var title = ""
var max_height = 900.0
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

func add_sound(stream: AudioStream, volume_db: float):
	var player = AudioStreamPlayer.new()
	player.set_script(Sounds)
	player.full_volume_db = volume_db
	player.stream = stream
	add_child(player)

func add_shape(size: Vector3, at: Vector3):
	var node = CollisionShape3D.new()
	node.shape = BoxShape3D.new()
	node.shape.size = size
	node.position = at
	add_child(node)

# Like add_shape, with an underside that slopes up at the edges and slides over curbs. Use it for everything that touches the ground
func add_hull(size: Vector3, at: Vector3):
	var half = 0.5*size
	var points = PackedVector3Array()
	for x in [ -1, 1 ]:
		for z in [ -1, 1 ]:
			points.append(Vector3(x*half.x, half.y, z*half.z))
			points.append(Vector3(x*half.x, HULL_RISE-half.y, z*half.z))
			points.append(Vector3(x*max(half.x-HULL_SLOPE, 0.3*half.x), -half.y, z*max(half.z-HULL_SLOPE, 0.3*half.z)))
	var hull = ConvexPolygonShape3D.new()
	hull.points = points
	var node = CollisionShape3D.new()
	node.shape = hull
	node.position = at
	add_child(node)

func _init():
	mass = 100.0
	collision_mask = SOLID_LAYERS
	add_to_group("vehicles")
	add_to_group("traffic_obstacles")
	physics_material_override = PhysicsMaterial.new()
	physics_material_override.friction = 0.6
	FollowCamera.add_to(self, Vector3(0, 2.6, 0), 11.0, 3.5).near = 0.5

func _process(delta):
	spin = move_toward(spin, float(is_driven), 0.5*delta)
	for blade in blades:
		blade.rotate_object_local(blades[blade], 30.0*spin*delta)

# Large aircraft need a camera farther away
func set_view(height: float, distance: float, rise: float):
	$cambase.position.y = height
	var camera = $cambase/Camera
	camera.position = Vector3(0, 0.6*rise, -distance)
	camera.min_distance = 0.6*distance
	camera.max_distance = 1.1*distance
	camera.max_height = rise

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
