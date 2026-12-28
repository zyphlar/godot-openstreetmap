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

var map = null

func _physics_process(delta):
	var wanted = run_speed*get_direction()
	var control = min((GROUND_CONTROL if is_on_floor() else AIR_CONTROL)*delta, 1.0)
	velocity.x = lerp(velocity.x, wanted.x, control)
	velocity.z = lerp(velocity.z, wanted.y, control)
	if is_on_floor() and Input.is_action_just_pressed("jump"):
		velocity.y = jump_speed
	velocity.y -= GRAVITY*delta
	move_and_slide()
	var pace = Vector2(velocity.x, velocity.z)
	if pace.length() > 1:
		rotation.y = 0.5*PI-pace.angle()
	$Model.anim("Run" if pace.length() > 1 else "Idle")
	if map != null:
		map.set_center(Vector2(position.x, position.z))

# Returns a direction on the ground with a length of up to 1
func get_direction() -> Vector2:
	var direction = Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
	var stick = Vector2(Input.get_joy_axis(0, JOY_AXIS_LEFT_X), Input.get_joy_axis(0, JOY_AXIS_LEFT_Y))
	if direction == Vector2.ZERO and stick.length() > DEAD_ZONE:
		direction = stick.limit_length(1.0)
	return direction.rotated(-get_viewport().get_camera_3d().global_rotation.y)
