extends "res://openstreetmap_demos/aircraft/aircraft.gd"

# What the biplane and the jet share. Planes need a few seconds on a runway before they can climb, and sink when they get too slow

const TAXI_SPEED = 10.0
const TURN_SPEED = 0.75
const MAX_PITCH = 0.42
const SINK_SPEED = 18.0

# Set these for every plane, in units and seconds
var max_speed = 75.0
# Carries itself from this speed on
var takeoff_speed = 26.0
var acceleration = 9.0
var braking = 13.0
# The engine pulls until this speed, which stays when the player lets go of the keys
var speed = 0.0

func _init():
	super()
	physics_material_override.friction = 0.05

func _physics_process(delta):
	gravity_scale = 0.0 if is_driven else 1.0
	if !is_driven:
		speed = 0.0
		return
	# The down key raises the nose like a control stick
	var drive = get_climb()
	var turn = Input.get_axis("ui_right", "ui_left")
	var climb = Input.get_axis("ui_up", "ui_down")
	if position.y > max_height:
		climb = min(climb, 0.0)
	var yaw = get_yaw()
	var ahead = Vector3(sin(yaw), 0, cos(yaw))
	var is_landed = get_height() < 0.4
	# Obstacles take the speed away
	var flown = linear_velocity.dot(global_basis.z)
	if flown < 0.6*speed-1.0:
		speed = max(flown, 0.0)
	speed = move_toward(speed, max_speed if drive > 0 else 0.0, delta*(acceleration*drive if drive > 0 else -braking*drive if is_landed else -0.6*braking*drive))
	if is_landed and drive == 0:
		speed = move_toward(speed, 0.0, 1.5*delta)
	var share = clamp(speed/takeoff_speed, 0.0, 1.0)
	if is_landed and (climb <= 0 or share < 1.0):
		var wanted = speed*ahead
		wanted.y = min(linear_velocity.y, -1.0)
		linear_velocity = wanted
		lean_towards(yaw+turn*TURN_SPEED*clamp(speed/TAXI_SPEED, 0.0, 1.0)/RESPONSE, 0.0, 0.0)
	else:
		var pitch = climb*MAX_PITCH*share
		var wanted = speed*(ahead*cos(pitch)+Vector3.UP*sin(pitch))
		wanted.y -= SINK_SPEED*(1.0-share*share)
		linear_velocity = linear_velocity.lerp(wanted, min(3.0*delta, 1.0))
		lean_towards(yaw+turn*TURN_SPEED/RESPONSE, pitch-0.5*(1.0-share), -0.75*turn)
	follow_with_map()
