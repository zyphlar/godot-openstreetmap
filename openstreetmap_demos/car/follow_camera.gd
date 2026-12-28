
extends Camera3D

# member variables here, example:
# var a=2
# var b="textvar"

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

func _physics_process(dt):
	var target  = get_parent().get_global_transform().origin
	var pos = get_global_transform().origin
	var up = Vector3(0,1,0)

	var delta = pos - target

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

	# TODO: turn a little up or down
	var t = get_transform()
	t.basis = Basis(t.basis[0], deg_to_rad(angle_v_adjust)) * t.basis
	set_transform(t)

func _ready():
	var node = self
	while node != null:
		if node is CollisionObject3D:
			collision_exception.append(node.get_rid())
			break
		else:
			node = node.get_parent()
	set_as_top_level(true)






