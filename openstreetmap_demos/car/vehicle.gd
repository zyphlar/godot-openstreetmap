extends VehicleBody3D

# member variables here, example:
# var a=2
# var b="textvar"

const STEER_SPEED = 1
const STEER_LIMIT = 0.4
const WHEEL_BASE = 2.76
# Raise this for sharper turns at speed, in meters per second squared
const MAX_TURN_ACCELERATION = 10.0

var steer_angle = 0
var steer_target = 0

var map = null

@export var max_engine_force = 40
@export var max_brake = 2.0

func _physics_process(delta):
	var force = 0
	var brake_action = Input.is_action_pressed("ui_select")
	steer_target=0
	var steer_limit = get_steer_limit()
	if (Input.is_action_pressed("ui_left")):
		steer_target += steer_limit
	if (Input.is_action_pressed("ui_right")):
		steer_target -= steer_limit
	if (Input.is_action_pressed("ui_up")):
		force += max_engine_force
	if (Input.is_action_pressed("ui_down")):
		force -= max_engine_force
	set_engine_force(force)
	set_brake(max_brake if brake_action else 0.0)
	if (steer_target < steer_angle):
		steer_angle -= STEER_SPEED*delta
		if (steer_target > steer_angle):
			steer_angle=steer_target
	elif (steer_target > steer_angle):
		steer_angle += STEER_SPEED*delta
		if (steer_target < steer_angle):
			steer_angle=steer_target
	set_steering(steer_angle)
	if force < 0 || brake_action:
		$BackLights.show()
	else:
		$BackLights.hide()
	if map == null:
		map = get_node("../Map")
	else:
		map.set_center(Vector2(position.x, position.z))

# Full steering when parking, and a narrower angle as the car gets faster
func get_steer_limit():
	return min(STEER_LIMIT, atan(WHEEL_BASE*MAX_TURN_ACCELERATION/max(linear_velocity.length_squared(), 0.01)))

# This also puts a flipped car back on its wheels
func teleport(lat, lon):
	position = Vector3(0, 0, 0)
	rotation = Vector3(0, 0, 0)
	linear_velocity = Vector3(0, 0, 0)
	angular_velocity = Vector3(0, 0, 0)
