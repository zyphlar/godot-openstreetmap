extends CharacterBody3D

# The player on foot. The arrow keys walk in the direction that the camera sees, and jumps reach low roofs

@export var run_speed : float = 8.0
@export var jump_speed : float = 10.0
const GRAVITY = 9.8
# How fast the person changes direction on the ground and in the air
const GROUND_CONTROL = 10.0
const AIR_CONTROL = 2.0
# Sticks inside this range do nothing
const DEAD_ZONE = 0.15
# People step onto curbs and other edges up to this height without a jump, in units
const STEP_HEIGHT = 0.45

var map = null

func _physics_process(delta):
	var wanted = run_speed*get_direction()
	var control = min((GROUND_CONTROL if is_on_floor() else AIR_CONTROL)*delta, 1.0)
	velocity.x = lerp(velocity.x, wanted.x, control)
	velocity.z = lerp(velocity.z, wanted.y, control)
	if is_on_floor() and Input.is_action_just_pressed("jump"):
		velocity.y = jump_speed
	velocity.y -= GRAVITY*delta
	step_up(delta)
	move_and_slide()
	var pace = Vector2(velocity.x, velocity.z)
	if pace.length() > 1:
		rotation.y = 0.5*PI-pace.angle()
	$Model.anim("Run" if pace.length() > 1 else "Idle")
	if map != null:
		map.set_center(Vector2(position.x, position.z))

# Moves onto a low edge ahead when there's room and a floor on top of it
func step_up(delta):
	var ahead = Vector3(velocity.x, 0, velocity.z)*delta
	if !is_on_floor() or velocity.y > 0 or ahead.length() < 0.01 or !test_move(global_transform, ahead):
		return
	var up = STEP_HEIGHT*Vector3.UP
	var reach = ahead+0.1*ahead.normalized()
	if test_move(global_transform, up) or test_move(global_transform.translated(up), reach):
		return
	var landing = KinematicCollision3D.new()
	if test_move(global_transform.translated(up+reach), -up, landing) and landing.get_normal().y > 0.7:
		position.y += STEP_HEIGHT+landing.get_travel().y+0.02

# Returns what the keys or the left stick ask for, with x to the right, y to the back and a length of up to 1
static func read_direction() -> Vector2:
	var direction = Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
	var stick = Vector2(Input.get_joy_axis(0, JOY_AXIS_LEFT_X), Input.get_joy_axis(0, JOY_AXIS_LEFT_Y))
	if direction == Vector2.ZERO and stick.length() > DEAD_ZONE:
		direction = stick.limit_length(1.0)
	return direction

# Returns a direction on the ground
func get_direction() -> Vector2:
	return read_direction().rotated(-get_viewport().get_camera_3d().global_rotation.y)
