extends Control

# Buttons and a stick for phones that press the same actions as the keyboard

const BUTTON_RADIUS = 46.0
const STICK_RADIUS = 70.0
const DEAD_ZONE = 0.3
# The short side of a phone screen fits this many units
const SCREEN_SIZE = 480
const FILL = Color(0.08, 0.12, 0.15, 0.55)
const PRESSED_FILL = Color(0.25, 0.45, 0.6, 0.7)

# Positions count from the bottom left corner, or from the bottom right one when x is negative
const CAR_BUTTONS = [
	{ action = "ui_left", at = Vector2(60, -150), icon = "left" },
	{ action = "ui_right", at = Vector2(166, -150), icon = "right" },
	{ action = "ui_up", at = Vector2(-60, -150), icon = "up" },
	{ action = "ui_down", at = Vector2(-166, -150), icon = "down" },
	{ action = "ui_select", at = Vector2(-113, -246), icon = "Brake" },
]
const PLAYER_BUTTONS = [ { action = "jump", at = Vector2(-70, -150), icon = "Jump" } ]
const STICK_POSITION = Vector2(100, -170)

var buttons = [ ]
var has_stick = false
# Fingers that started on a control, by touch index
var touches = { }
var stick_finger = -1
var is_mouse_on_control = false
var pressed = { }

static func is_phone() -> bool:
	return OS.has_feature("mobile") or OS.has_feature("web_android") or OS.has_feature("web_ios")

# Makes the interface large enough for fingers
static func scale_interface(window: Window):
	window.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	window.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	window.content_scale_size = Vector2i(SCREEN_SIZE, SCREEN_SIZE)

func _ready():
	var scene = owner.get_parent()
	if scene.has_node("Car"):
		buttons = CAR_BUTTONS
	else:
		has_stick = true
		if scene.has_node("Player"):
			buttons = PLAYER_BUTTONS
	visible = false
	if is_phone():
		start()

func start():
	visible = true
	scale_interface(get_window())

func release_all():
	touches.clear()
	stick_finger = -1
	update_actions()

func _exit_tree():
	release_all()

func _notification(what):
	# The system doesn't report fingers that leave while another app is in front
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_APPLICATION_PAUSED:
		release_all()

func _input(event):
	if event is InputEventScreenTouch:
		if !visible:
			start()
			return
		if event.pressed and is_on_control(event.position):
			touches[event.index] = event.position
			if is_on_stick(event.position):
				stick_finger = event.index
		elif touches.erase(event.index):
			if stick_finger == event.index:
				stick_finger = -1
		else:
			return
	elif event is InputEventScreenDrag and touches.has(event.index):
		touches[event.index] = event.position
	elif event is InputEventMouse and event.device == InputEvent.DEVICE_ID_EMULATION:
		# Touches also arrive as mouse events, which would turn the camera
		if event is InputEventMouseButton and event.pressed:
			is_mouse_on_control = visible and is_on_control(event.position)
		if is_mouse_on_control:
			get_viewport().set_input_as_handled()
		return
	else:
		return
	get_viewport().set_input_as_handled()
	update_actions()

func place(at: Vector2) -> Vector2:
	return Vector2(at.x if at.x > 0 else size.x+at.x, size.y+at.y)

func is_on_stick(point: Vector2) -> bool:
	return has_stick and point.distance_to(place(STICK_POSITION)) < 1.3*STICK_RADIUS

func is_on_control(point: Vector2) -> bool:
	return is_on_stick(point) or buttons.any(func(button): return is_on_button(point, button))

func is_on_button(point: Vector2, button) -> bool:
	return point.distance_to(place(button.at)) < 1.1*BUTTON_RADIUS

# Returns the stick position from -1 to 1 on both axes
func get_stick() -> Vector2:
	if stick_finger < 0:
		return Vector2.ZERO
	return ((touches[stick_finger]-place(STICK_POSITION))/STICK_RADIUS).limit_length(1.0)

func update_actions():
	var wanted = { }
	for button in buttons:
		if touches.values().any(func(point): return is_on_button(point, button)):
			wanted[button.action] = true
	var stick = get_stick()
	if stick.length() > DEAD_ZONE:
		var direction = stick.normalized()
		if direction.x < -0.38: wanted["ui_left"] = true
		if direction.x > 0.38: wanted["ui_right"] = true
		if direction.y < -0.38: wanted["ui_up"] = true
		if direction.y > 0.38: wanted["ui_down"] = true
	for action in pressed:
		if !wanted.has(action):
			Input.action_release(action)
	for action in wanted:
		if !pressed.has(action):
			Input.action_press(action)
	pressed = wanted
	queue_redraw()

func _draw():
	for button in buttons:
		var center = place(button.at)
		draw_circle(center, BUTTON_RADIUS, PRESSED_FILL if pressed.has(button.action) else FILL)
		var turns = [ "right", "down", "left", "up" ].find(button.icon)
		if turns < 0:
			draw_string(get_theme_default_font(), center+Vector2(-BUTTON_RADIUS, 6), button.icon, HORIZONTAL_ALIGNMENT_CENTER, 2*BUTTON_RADIUS, 18)
		else:
			var arrow = [ Vector2(20, 0), Vector2(-12, -18), Vector2(-12, 18) ].map(func(point): return center+point.rotated(0.5*PI*turns))
			draw_colored_polygon(PackedVector2Array(arrow), Color.WHITE)
	if has_stick:
		var center = place(STICK_POSITION)
		draw_circle(center, STICK_RADIUS, FILL)
		draw_circle(center+0.6*STICK_RADIUS*get_stick(), 0.4*STICK_RADIUS, Color(1, 1, 1, 0.6))
