extends "res://openstreetmap_demos/aircraft/aircraft.gd"

# Needs a few seconds on a runway before it can climb, and sinks when it gets too slow

const MAX_SPEED = 75.0
const TAXI_SPEED = 10.0
# Carries itself from this speed on
const TAKEOFF_SPEED = 26.0
const ACCELERATION = 9.0
const BRAKING = 13.0
const TURN_SPEED = 0.75
const MAX_PITCH = 0.42
const SINK_SPEED = 18.0

# The propeller pulls until this speed, which stays when the player lets go of the keys
var speed = 0.0

func _init():
	super()
	title = "Biplane"
	add_sound(preload("res://openstreetmap_demos/aircraft/sounds/propeller.wav"), -23.0)
	add_model(Models.biplane())
	blades[add_model(Models.propeller(), Vector3(0, 1.35, 2.4))] = Vector3.BACK
	add_hull(Vector3(1.9, 1.9, 2.6), Vector3(0, 0.95, 1.1))
	add_shape(Vector3(Models.WING_SPAN, 0.3, 1.3), Vector3(0, 2.75, 0.95))
	add_shape(Vector3(0.6, 1.4, 3.8), Vector3(0, 0.95, -2.1))
	physics_material_override.friction = 0.05

func get_doors() -> Array:
	return [ Vector3(1.7, 0.5, -1.2), Vector3(-1.7, 0.5, -1.2), Vector3(0, 0.5, -5.2), Vector3(0, 0.5, 3.6) ]

func _physics_process(delta):
	gravity_scale = 0.0 if is_driven else 1.0
	if !is_driven:
		speed = 0.0
		return
	# The down key lifts the nose like a control stick
	var drive = get_climb()
	var turn = Input.get_axis("ui_right", "ui_left")
	var climb = Input.get_axis("ui_up", "ui_down")
	if position.y > MAX_HEIGHT:
		climb = min(climb, 0.0)
	var yaw = get_yaw()
	var ahead = Vector3(sin(yaw), 0, cos(yaw))
	var is_landed = get_height() < 0.4
	# Obstacles take the speed away
	var flown = linear_velocity.dot(global_basis.z)
	if flown < 0.6*speed-1.0:
		speed = max(flown, 0.0)
	speed = move_toward(speed, MAX_SPEED if drive > 0 else 0.0, delta*(ACCELERATION*drive if drive > 0 else -BRAKING*drive if is_landed else -0.6*BRAKING*drive))
	if is_landed and drive == 0:
		speed = move_toward(speed, 0.0, 1.5*delta)
	var share = clamp(speed/TAKEOFF_SPEED, 0.0, 1.0)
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
