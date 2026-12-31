extends Control

# Buttons and a stick for phones that press the same actions as the keyboard

const BUTTON_RADIUS = 46.0
const STICK_RADIUS = 70.0
# Walking and flying go straight while the stick leans to the side by less than this
const STRAIGHT_ZONE = 0.25
# Raise this to make the whole interface larger on phones
const INTERFACE_SCALE = 0.86
# Browser bars can leave a very low window, and the controls need this many units
const MIN_SCREEN_SIZE = 340
const FONT_SIZE = 24
const FILL = Color(0.08, 0.12, 0.15, 0.55)
const PRESSED_FILL = Color(0.25, 0.45, 0.6, 0.7)

# Positions count from the bottom left corner, from the bottom right one when x is negative, and from the middle when x is zero
const CAR_BUTTONS = [
	{ action = "ui_left", at = Vector2(60, -150), icon = "left" },
	{ action = "ui_right", at = Vector2(166, -150), icon = "right" },
	{ action = "ui_up", at = Vector2(-60, -150), icon = "up" },
	{ action = "ui_down", at = Vector2(-166, -150), icon = "down" },
	{ action = "ui_select", at = Vector2(-113, -246), icon = "Brake" },
]
const AIRCRAFT_BUTTONS = [
	{ action = "climb", at = Vector2(-70, -250), icon = "up" },
	{ action = "descend", at = Vector2(-70, -150), icon = "down" },
]
const TRAIN_BUTTONS = [ { action = "ui_select", at = Vector2(-70, -150), icon = "Horn" } ]
const PLAYER_BUTTONS = [ { action = "jump", at = Vector2(-70, -150), icon = "Jump" } ]
# Gets in and out of vehicles, and only shows up when that's possible
const USE_BUTTON = { action = "use_vehicle", at = Vector2(-70, -350), icon = "" }
const STICK_POSITION = Vector2(100, -170)
# Phones held upright drive the car with this stick alone
const CAR_STICK_POSITION = Vector2(0, -190)
# Pulling the stick back brakes above this speed and reverses below it, in meters per second
const REVERSE_SPEED = 0.5

var buttons = [ ]
var has_stick = false
var stick_position = STICK_POSITION
# Only set while the player drives
var car : VehicleBody3D = null
# Only the vehicle demo has one
var driver = null
var offer = ""
# Fingers that started on a control, by touch index
var touches = { }
var stick_finger = -1
var is_mouse_on_control = false
# Strengths from 0 to 1 by action
var pressed = { }

static func is_phone() -> bool:
	return OS.has_feature("mobile") or OS.has_feature("web_android") or OS.has_feature("web_ios")

# Follows the scale of the system, and gives the interface the same physical size on all phones, also after they turn
static func scale_interface(window: Window, is_for_fingers = is_phone()):
	var is_known = window.has_meta("is_for_fingers")
	window.set_meta("is_for_fingers", is_for_fingers)
	var rescale = func():
		var factor = get_screen_scale()
		if window.get_meta("is_for_fingers"):
			factor = min(INTERFACE_SCALE*factor, float(min(window.size.x, window.size.y))/MIN_SCREEN_SIZE)
		if factor > 0 and !is_equal_approx(window.content_scale_factor, factor):
			window.content_scale_factor = factor
	rescale.call()
	if !is_known:
		window.size_changed.connect(rescale)

# Asks for the screen of the window without its number, because Wayland rounds the scale otherwise
static func get_screen_scale() -> float:
	# Windows only tells the resolution, where 96 means no scaling
	if OS.has_feature("windows"):
		return max(DisplayServer.screen_get_dpi()/96.0, 1.0)
	# Android rounds its scale down to a few steps, and browsers on the same phone don't. Its resolution counts from 160
	if OS.has_feature("android"):
		return max(DisplayServer.screen_get_dpi()/160.0, 1.0)
	return max(DisplayServer.screen_get_scale(), 1.0)

# Use this theme for buttons and text boxes that fingers have to hit
static func get_phone_theme() -> Theme:
	var theme = Theme.new()
	theme.default_font_size = FONT_SIZE
	theme.set_constant("v_separation", "PopupMenu", 26)
	for type in [ "Button", "OptionButton", "LineEdit" ]:
		for state in ThemeDB.get_default_theme().get_stylebox_list(type):
			var box = ThemeDB.get_default_theme().get_stylebox(state, type).duplicate()
			box.content_margin_top = 13
			box.content_margin_bottom = 13
			box.content_margin_left = 16
			if type != "OptionButton":
				box.content_margin_right = 16
			theme.set_stylebox(state, type, box)
	return theme

func _ready():
	var scene = owner.get_parent()
	driver = scene.get_node("Driver")
	driver.changed.connect(choose_controls)
	resized.connect(choose_controls)
	choose_controls()
	visible = false
	scale_interface(get_window())
	if is_phone():
		start()

# Phones start right away, and computers do after the first touch
var is_started = false

func start():
	is_started = true
	visible = true
	scale_interface(get_window(), true)
	# The scene around the interface has to be ready first
	owner.use_phone_layout.call_deferred()

# Upright phones drive with the stick, and wide ones with the buttons
func choose_controls():
	car = driver.body as VehicleBody3D
	offer = driver.get_offer()
	var new_buttons = (PLAYER_BUTTONS if driver.is_walking() else AIRCRAFT_BUTTONS if driver.body.has_method("get_climb") else TRAIN_BUTTONS if driver.body.has_method("choose_track") else [ ]).duplicate()
	if car != null:
		new_buttons = CAR_BUTTONS.duplicate() if size.y <= size.x else [ ]
	var had_stick = has_stick
	has_stick = car == null or new_buttons.is_empty()
	stick_position = CAR_STICK_POSITION if car != null else STICK_POSITION
	var is_same_layout = has_stick == had_stick and new_buttons == buttons.filter(func(button): return button.action != USE_BUTTON.action)
	if offer != "":
		var button = USE_BUTTON.duplicate()
		button.icon = offer
		new_buttons.append(button)
	if new_buttons != buttons:
		buttons = new_buttons
		# Fingers keep the other controls when only the offer changes
		if is_same_layout:
			update_actions()
		else:
			release_all()

func _process(_delta):
	if driver != null and driver.get_offer() != offer:
		choose_controls()

func _physics_process(_delta):
	# Braking turns into reversing while the finger stays still
	if car != null and stick_finger >= 0:
		update_actions()

# The loading screen has no use for the controls
func set_enabled(is_enabled: bool):
	release_all()
	visible = is_enabled and is_started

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
			if !is_started:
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
	if at.x == 0:
		return Vector2(0.5*size.x, size.y+at.y)
	return Vector2(at.x if at.x > 0 else size.x+at.x, size.y+at.y)

func is_on_stick(point: Vector2) -> bool:
	return has_stick and point.distance_to(place(stick_position)) < 1.3*STICK_RADIUS

func is_on_control(point: Vector2) -> bool:
	return is_on_stick(point) or buttons.any(func(button): return is_on_button(point, button))

func is_on_button(point: Vector2, button) -> bool:
	return point.distance_to(place(button.at)) < 1.1*BUTTON_RADIUS

# Returns the stick position from -1 to 1 on both axes
func get_stick() -> Vector2:
	if stick_finger < 0:
		return Vector2.ZERO
	return ((touches[stick_finger]-place(stick_position))/STICK_RADIUS).limit_length(1.0)

# Gives full strength before the edge, which leaves room to accelerate and steer at once
static func get_strength(amount: float) -> float:
	return clampf((absf(amount)-0.15)/0.45, 0.0, 1.0)

func get_car_actions(stick: Vector2) -> Dictionary:
	var wanted = { }
	var turn = get_strength(stick.x)
	var drive = get_strength(stick.y)
	if turn > 0:
		wanted["ui_left" if stick.x < 0 else "ui_right"] = turn
	if drive > 0:
		var is_rolling = car.linear_velocity.dot(car.global_basis.z) > REVERSE_SPEED
		wanted["ui_up" if stick.y < 0 else "ui_select" if is_rolling else "ui_down"] = drive
	return wanted

# Turns get stronger slowly, because the camera follows and small mistakes would add up to a circle
static func get_walk_actions(stick: Vector2) -> Dictionary:
	var wanted = { }
	var turn = pow(clampf((absf(stick.x)-STRAIGHT_ZONE)/(1.0-STRAIGHT_ZONE), 0.0, 1.0), 1.5)
	var drive = get_strength(stick.y)
	if turn > 0:
		wanted["ui_left" if stick.x < 0 else "ui_right"] = turn
	if drive > 0:
		wanted["ui_up" if stick.y < 0 else "ui_down"] = drive
	return wanted

func update_actions():
	var wanted = { }
	for button in buttons:
		if touches.values().any(func(point): return is_on_button(point, button)):
			wanted[button.action] = 1.0
	var stick = get_stick()
	if car != null:
		wanted.merge(get_car_actions(stick))
	else:
		wanted.merge(get_walk_actions(stick))
	for action in pressed:
		if !wanted.has(action):
			Input.action_release(action)
	for action in wanted:
		if pressed.get(action) != wanted[action]:
			Input.action_press(action, wanted[action])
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
		var center = place(stick_position)
		draw_circle(center, STICK_RADIUS, FILL)
		draw_circle(center+0.6*STICK_RADIUS*get_stick(), 0.4*STICK_RADIUS, Color(1, 1, 1, 0.6))
