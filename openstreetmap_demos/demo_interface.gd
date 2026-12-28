extends CanvasLayer

const Horizon = preload("res://addons/openstreetmap/horizon.gd")
const TouchControls = preload("res://openstreetmap_demos/touch_controls.gd")

# Phones get larger buttons
var is_phone_layout = false

@onready var map = get_node("../Map")
@onready var driver = get_node("../Driver")

const Browser = preload("res://addons/openstreetmap/scripts/browser.gd")
# Phones draw the scene with at most this many pixels, and buttons and text stay sharp
const PHONE_PIXELS = 1000000.0
const ELEVATION_CREDITS = "https://github.com/tilezen/joerd/blob/master/docs/attribution.md"

func _ready():
	place_buttons()
	if osm.terrain:
		add_elevation_credits()
	# Phones and browsers have no time left for so much on flat ground, where only aircraft see it
	if osm.terrain or !(OS.has_feature("mobile") or OS.has_feature("web")):
		show_far_ground.call_deferred()
		driver.changed.connect(show_far_ground)
	hide_sky_edge.call_deferred()
	if OS.has_feature("mobile") or Browser.is_on_phone():
		limit_pixels()
		get_viewport().size_changed.connect(limit_pixels)

func limit_pixels():
	var screen = Vector2(get_window().size)
	get_viewport().scaling_3d_scale = clamp(sqrt(PHONE_PIXELS/max(screen.x*screen.y, 1.0)), 0.4, 1.0)

# Cameras in the demos only see the closest tiles otherwise
func show_far_ground():
	var camera = get_viewport().get_camera_3d()
	if camera != null:
		camera.far = max(camera.far, Horizon.VIEW_DISTANCE)

# The sky below the horizon has the color of the haze
func hide_sky_edge():
	var environment = get_viewport().find_world_3d().environment
	if environment != null and environment.sky != null and environment.sky.sky_material is ProceduralSkyMaterial:
		var sky = environment.sky.sky_material
		sky.ground_horizon_color = sky.sky_horizon_color
		sky.ground_bottom_color = sky.sky_horizon_color

func add_elevation_credits():
	var link = $Attribution.duplicate()
	link.text = "Elevation: Terrain Tiles"
	link.uri = ELEVATION_CREDITS
	link.offset_top -= 22
	link.offset_bottom -= 22
	add_child(link)
	# Loading covers the game but not its credits
	move_child(link, $Attribution.get_index())

func _process(_delta):
	$FPS.text = "%d FPS" % Performance.get_monitor(Performance.TIME_FPS)
	$Loading.text = get_loading_text()
	# Phones get a button for it
	var offer = driver.get_offer() if !$LoadingScreen.visible and !$TouchControls.visible and !$Minimap.is_large else ""
	$Offer.text = "E  "+offer if offer != "" else ""
	if $LoadingScreen.visible:
		$LoadingScreen/Progress.value = 100.0*map.get_loading_progress() if map.is_loading else 100.0
	if $FullScreen.visible != can_switch_screen() or $FullScreen.text != get_screen_text():
		place_buttons()

# Hides everything but the buttons while the game is paused
func show_loading(is_open: bool):
	$LoadingScreen.visible = is_open
	$HUD.visible = !is_open
	$Minimap.visible = !is_open
	if $Minimap.is_large:
		$Minimap.open(false)
	$FPS.visible = !is_open
	$TouchControls.set_enabled(!is_open)
	place_buttons()

func get_loading_text() -> String:
	var preparation = http.get_preparation_text()
	if preparation != "" and map != null and map.is_center_missing():
		return preparation
	if $LoadingScreen.visible and osm.map_server != "" and !has_trouble():
		return "Loading map" if map.is_loading else "Almost ready"
	# Tiles in the distance load without a message
	if map == null or !map.is_center_missing():
		return ""
	var missing = map.count_missing_tiles()
	if osm.map_server == "":
		return "No map server is set, see README.md"
	if has_trouble():
		return http.trouble
	return "Loading map, %d of %d" % [ (2*map.size+1)*(2*map.size+1)-missing, (2*map.size+1)*(2*map.size+1) ]

func has_trouble() -> bool:
	return http.is_waiting() and http.trouble != ""

# Phones run the app in full screen anyway, and iPhones don't let pages fill the screen
static func can_switch_screen() -> bool:
	if OS.has_feature("web"):
		return !is_full_screen() and JavaScriptBridge.eval("document.fullscreenEnabled === true && !matchMedia('(display-mode: fullscreen)').matches", true)
	return OS.has_feature("pc")

static func is_full_screen() -> bool:
	return DisplayServer.window_get_mode() in [ DisplayServer.WINDOW_MODE_FULLSCREEN, DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN ]

static func get_screen_text() -> String:
	return "Leave full screen" if is_full_screen() else "Full screen"

# The window gets this mode back when it leaves full screen
static var window_mode = DisplayServer.WINDOW_MODE_WINDOWED

static func switch_screen():
	if is_full_screen():
		DisplayServer.window_set_mode(window_mode)
	else:
		window_mode = DisplayServer.window_get_mode()
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)

# Browsers have their own shortcut
static func switch_screen_with_key(event: InputEvent):
	if event is InputEventKey and event.keycode == KEY_F11 and event.pressed and !event.echo and OS.has_feature("pc"):
		switch_screen()

func _unhandled_key_input(event):
	switch_screen_with_key(event)

func use_phone_layout():
	is_phone_layout = true
	var theme = TouchControls.get_phone_theme()
	for button in [ $BackToMenu, $FullScreen ]:
		button.theme = theme
	$BackToMenu.text = "Menu"
	$Minimap.place_map()
	place_buttons()

func place_buttons():
	$FullScreen.visible = can_switch_screen()
	$FullScreen.text = get_screen_text()
	var y = 0.0
	for control in [ $BackToMenu, $FullScreen, $FPS ]:
		if control.visible:
			control.position.y = y
			control.reset_size()
			y += control.size.y+4

func _on_BackToMenu_pressed():
	get_tree().change_scene_to_file("res://openstreetmap_demos/menu.tscn")
