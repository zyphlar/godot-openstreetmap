extends CanvasLayer

const TouchControls = preload("res://openstreetmap_demos/touch_controls.gd")

# Phones get larger buttons, and a button that opens the location form
var is_phone_layout = false

@onready var locations = get_node_or_null("../Locations")
@onready var map = get_node_or_null("../Map")

func _ready():
	$FullScreen.visible = can_fill_screen()
	place_buttons()

func _process(_delta):
	$FPS.text = "%d FPS" % Performance.get_monitor(Performance.TIME_FPS)
	$Loading.text = get_loading_text()
	if $LoadingScreen.visible:
		$LoadingScreen/Progress.value = 100.0*map.get_loading_progress() if map.is_loading else 100.0
	if $FullScreen.visible != can_fill_screen():
		$FullScreen.visible = can_fill_screen()
		place_buttons()

# Hides everything but the menu and the location form while the game is paused
func show_loading(is_open: bool):
	$LoadingScreen.visible = is_open
	$HUD.visible = !is_open
	$FPS.visible = !is_open
	$TouchControls.set_enabled(!is_open)
	place_buttons()

func get_loading_text() -> String:
	if $LoadingScreen.visible and osm.map_server != "" and !http.is_waiting():
		return "Loading map" if map.is_loading else "Almost ready"
	# Tiles in the distance load without a message
	if map == null or !map.is_center_missing():
		return ""
	var missing = map.count_missing_tiles()
	if osm.map_server == "":
		return "No map server is set, see README.md"
	if http.is_waiting():
		return "The map server is busy, trying again soon"
	return "Loading map, %d of %d" % [ (2*map.size+1)*(2*map.size+1)-missing, (2*map.size+1)*(2*map.size+1) ]

# Only browser pages need the button, and iPhones don't let pages fill the screen
static func can_fill_screen() -> bool:
	return OS.has_feature("web") and DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_FULLSCREEN and JavaScriptBridge.eval("document.fullscreenEnabled === true && !matchMedia('(display-mode: fullscreen)').matches", true)

static func fill_screen():
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)

func use_phone_layout():
	is_phone_layout = true
	var theme = TouchControls.get_phone_theme()
	for button in [ $BackToMenu, $FullScreen, $Location ]:
		button.theme = theme
	$BackToMenu.text = "Menu"
	$Location.visible = locations != null
	if locations != null:
		locations.use_phone_layout(theme)
		locations.closed.connect(show_locations.bind(false))
		show_locations(false)
	place_buttons()

func place_buttons():
	var y = 0.0
	for control in [ $BackToMenu, $FullScreen, $FPS ]:
		if control.visible:
			control.position.y = y
			control.reset_size()
			y += control.size.y+4

func show_locations(is_open: bool):
	locations.visible = is_open
	$Location.text = "Close" if is_open else "Location"
	$TouchControls.set_enabled(!is_open and !$LoadingScreen.visible)
	# These would show through the form
	$HUD.visible = !is_open and !$LoadingScreen.visible
	$Loading.visible = !is_open

func _on_Location_pressed():
	show_locations(!locations.visible)

func _on_BackToMenu_pressed():
	get_tree().change_scene_to_file("res://openstreetmap_demos/menu.tscn")
