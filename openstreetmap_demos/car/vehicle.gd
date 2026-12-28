extends VehicleBody3D

const STEER_SPEED = 1
const STEER_LIMIT = 0.4
const WHEEL_BASE = 2.76
# Raise this for sharper turns at speed, in meters per second squared
const MAX_TURN_ACCELERATION = 10.0
# Keeps the car on its wheels when it scrapes along a railing, and lower values make it lean more
const ROLL_STIFFNESS = 900.0
const ROLL_DAMPING = 90.0
# A car that lies on its side or roof for this many seconds gets back on its wheels
const MAX_FLIPPED_TIME = 2.0
# The top speed in real meters per second, which is 75 mph
const MAX_SPEED = 33.53
# The engine fades out within this many meters per second of the top speed
const SPEED_FADE = 0.2
# Without any key, the car holds itself in place below this speed, also on hills
const HOLD_SPEED = 0.7

var steer_angle = 0
var steer_target = 0

var flipped_time = 0.0

var map = null
# The map shows this
var title = "Car"
# The driver node sets this, and parked cars ignore the keys
var is_driven = true

# Nobody gets out above this speed
const MAX_EXIT_SPEED = 4.0

func can_leave() -> bool:
	return linear_velocity.length() < MAX_EXIT_SPEED

# Places beside the car for people who get out, and the roof comes last
func get_doors() -> Array:
	return [ Vector3(1.6, 0.5, 0.3), Vector3(-1.6, 0.5, 0.3), Vector3(0, 0.5, -3.2), Vector3(0, 0.5, 3.4), Vector3(0, 1.6, 0) ]

@export var max_engine_force = 40
@export var max_brake = 2.0

func _physics_process(delta):
	# Sticks press these partly, and keys press them fully
	var brake_action = Input.get_action_strength("ui_select") if is_driven else 1.0
	var force = max_engine_force*Input.get_axis("ui_down", "ui_up") if is_driven else 0.0
	steer_target = get_steer_limit()*Input.get_axis("ui_right", "ui_left") if is_driven else 0.0
	set_engine_force(limit_speed(force))
	set_brake(max_brake if force == 0 and linear_velocity.length() < HOLD_SPEED else max_brake*brake_action)
	if (steer_target < steer_angle):
		steer_angle -= STEER_SPEED*delta
		if (steer_target > steer_angle):
			steer_angle=steer_target
	elif (steer_target > steer_angle):
		steer_angle += STEER_SPEED*delta
		if (steer_target < steer_angle):
			steer_angle=steer_target
	set_steering(steer_angle)
	resist_rolling(self)
	stand_up_when_flipped(delta)
	if is_driven and (force < 0 || brake_action > 0):
		$BackLights.show()
	else:
		$BackLights.hide()
	if map == null:
		map = get_node("../Map")
	elif is_driven:
		map.set_center(Vector2(position.x, position.z))

# Reaches the same top speed at every latitude, and holds the car back when it rolls downhill faster than that
func limit_speed(force: float) -> float:
	var scale = 1.0 if map == null else osm.units_per_meter(int(map.reference_position.y))
	var ahead = linear_velocity.dot(global_basis.z)/scale
	var room = clamp((MAX_SPEED-abs(ahead))/SPEED_FADE, -1.0, 1.0)
	if room < 0:
		return max_engine_force*room*sign(ahead)
	return force*room*lerp(1.0, scale, abs(ahead)/MAX_SPEED) if force*ahead > 0 else force

# Full steering when parking, and a narrower angle as the car gets faster
func get_steer_limit():
	return min(STEER_LIMIT, atan(WHEEL_BASE*MAX_TURN_ACCELERATION/max(linear_velocity.length_squared(), 0.01)))

static func resist_rolling(car: VehicleBody3D):
	var ground = Vector3.ZERO
	for wheel in car.get_children():
		if wheel is VehicleWheel3D and wheel.is_in_contact() and wheel.get_contact_normal().y > 0.7:
			ground += wheel.get_contact_normal()
	var up = Vector3.UP if ground == Vector3.ZERO else ground.normalized()
	var ahead = car.global_basis.z
	var lean = car.global_basis.y.cross(up).dot(ahead)
	car.apply_torque(ahead*(ROLL_STIFFNESS*lean-ROLL_DAMPING*car.angular_velocity.dot(ahead)))

# Turns the car upright in the same place, facing the way that it did before
func stand_up_when_flipped(delta):
	var is_flipped = global_basis.y.y < 0.4 and linear_velocity.length() < 1.0
	flipped_time = flipped_time+delta if is_flipped else 0.0
	if flipped_time < MAX_FLIPPED_TIME:
		return
	flipped_time = 0.0
	rotation = Vector3(0, atan2(global_basis.z.x, global_basis.z.z), 0)
	position.y += 1.0
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	reset_physics_interpolation()
