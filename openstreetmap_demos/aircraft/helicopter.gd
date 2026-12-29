extends "res://openstreetmap_demos/aircraft/aircraft.gd"

# Hovers in place without any key

const MAX_SPEED = 65.0
const MAX_BACK_SPEED = 15.0
const CLIMB_SPEED = 16.0
const ACCELERATION = 14.0
const TURN_SPEED = 1.3

func _init():
	super()
	title = "Helicopter"
	add_sound(preload("res://openstreetmap_demos/aircraft/sounds/rotor.wav"), -20.0)
	add_model(Models.helicopter())
	blades[add_model(Models.rotor(), Vector3(0, 3.0, -0.1))] = Vector3.UP
	blades[add_model(Models.tail_rotor(), Vector3(0.2, 2.35, -5.6))] = Vector3.RIGHT
	add_shape(Vector3(2.0, 2.2, 4.2), Vector3(0, 1.1, 0.4))
	add_shape(Vector3(0.4, 0.6, 4.0), Vector3(0, 1.9, -3.6))

func get_doors() -> Array:
	return [ Vector3(1.9, 0.5, 0.9), Vector3(-1.9, 0.5, 0.9), Vector3(0, 0.5, 3.6), Vector3(0, 0.5, -7.0) ]

func _physics_process(delta):
	# The rotor has to turn fast enough first
	var is_flying = is_driven and spin > 0.6
	gravity_scale = 0.0 if is_flying else 1.0
	if !is_flying:
		return
	var drive = Input.get_axis("ui_down", "ui_up")
	var turn = Input.get_axis("ui_right", "ui_left")
	var climb = get_climb()
	if position.y > MAX_HEIGHT:
		climb = min(climb, 0.0)
	var is_landed = get_height() < 0.3 and climb <= 0
	var yaw = get_yaw()
	var ahead = Vector3(sin(yaw), 0, cos(yaw))
	var wanted = Vector3.ZERO if is_landed else ahead*(drive*MAX_SPEED if drive > 0 else drive*MAX_BACK_SPEED)
	# Settles on its skids instead of floating just above the ground
	wanted.y = climb*CLIMB_SPEED if !is_landed else -1.0
	if climb < 0:
		wanted.y = max(wanted.y, -1.0-get_height())
	linear_velocity = linear_velocity.move_toward(wanted, ACCELERATION*delta)
	if is_landed:
		lean_towards(yaw, 0.0, 0.0)
	else:
		var push = clamp((wanted-linear_velocity).dot(ahead)/MAX_SPEED, -1.0, 1.0)
		lean_towards(yaw+turn*TURN_SPEED/RESPONSE, -0.3*push-0.12*drive, -0.25*turn*linear_velocity.length()/MAX_SPEED)
	follow_with_map()
