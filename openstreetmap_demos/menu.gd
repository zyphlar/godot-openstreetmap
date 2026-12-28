extends ScrollContainer

const TouchControls = preload("res://openstreetmap_demos/touch_controls.gd")
const DemoInterface = preload("res://openstreetmap_demos/demo_interface.gd")
const Browser = preload("res://addons/openstreetmap/scripts/browser.gd")

# Firefox and browsers based on it read this setting, with the domain of the page filled in
const PROTECTION_SETTING = '[{"firstPartyDomain":"%s","overrides":"-WebGLRenderCapability,-CanvasRandomization,-CanvasImageExtractionPrompt,-CanvasExtractionBeforeUserInputIsBlocked"}]'
# LibreWolf ignores the setting for other browsers, and the address of the page is filled in here
const PROTECTION_HELP = """LibreWolf
1. Open about:config in a new tab and search for
    privacy.resistFingerprinting.exemptedDomains
2. Add %s there, after a comma if it has a value already.
3. Close this page and open it again.

Firefox, IronFox and similar browsers
1. Open about:config in a new tab and search for
    privacy.fingerprintingProtection.granularOverrides
2. Copy the setting below, paste it there and save it.
3. Close this page and open it again.

Other browsers
Turn off the protection against fingerprinting for this site and reload the page."""

# Enter in the location form starts the demo that was played last
const DEMO_VARIABLE = "Demo"
const DEFAULT_DEMO = "res://openstreetmap_demos/car/test.tscn"

@onready var box = $Center/VBoxContainer
@onready var notice = box.get_node("Protection/Text").text

func _ready():
	TouchControls.scale_interface(get_window())
	if TouchControls.is_phone():
		theme = TouchControls.get_phone_theme()
	Browser.update_app()
	if OS.has_feature("web"):
		if !JavaScriptBridge.pwa_update_available.is_connected(Browser.update_app):
			JavaScriptBridge.pwa_update_available.connect(Browser.update_app)
		Browser.check_for_update()
		find_downloads()
	box.get_node("Protection").visible = Browser.hides_graphics()
	box.get_node("Sound").visible = !Browser.has_sound()
	box.get_node("Version").text = "Version "+ProjectSettings.get_setting("application/config/version")
	show_storage()
	resized.connect(fit_notice)
	fit_notice()

# Narrow phones wrap the text of the notice earlier, and low ones need the buttons side by side
func fit_notice():
	var is_low = size.y < 420
	box.get_node("Locations").set_low(is_low)
	box.get_node("Locations").custom_minimum_size.x = min(size.x-24, 460 if TouchControls.is_phone() else 360)
	box.get_node("Protection").custom_minimum_size.x = min(size.x-24, 560)
	box.get_node("Sound").custom_minimum_size.x = min(size.x-24, 560)
	box.get_node("Buttons").columns = 2 if is_low else 1
	box.get_node("Downloads").columns = box.get_node("Buttons").columns

func _process(_delta):
	box.get_node("Buttons/FullScreen").visible = DemoInterface.can_switch_screen()
	box.get_node("Buttons/FullScreen").text = DemoInterface.get_screen_text()

func _unhandled_key_input(event):
	DemoInterface.switch_screen_with_key(event)

# The first press only asks, because all maps have to be downloaded again afterward
var is_asking = false

func show_storage():
	is_asking = false
	var size = osm.storage_size()
	box.get_node("Buttons/Storage").text = "Clear storage (%s)" % String.humanize_size(size) if size > 0 else "Storage is empty"
	box.get_node("Buttons/Storage").disabled = size == 0

func _on_Storage_pressed():
	if is_asking:
		osm.clear_storage()
		show_storage()
	else:
		is_asking = true
		box.get_node("Buttons/Storage").text = "Delete all stored maps?"

func _on_FullScreen_pressed():
	DemoInterface.switch_screen()

func start_last_demo():
	var demo = game_state.get_var(DEMO_VARIABLE, DEFAULT_DEMO)
	# Older versions had more demos
	_on_Button_pressed(demo if ResourceLoader.exists(demo) else DEFAULT_DEMO)

# The menu keeps running while a demo loads, except in browsers without threads
func _on_Button_pressed(path):
	game_state.set_var(DEMO_VARIABLE, path)
	if !box.get_node("Locations").save_place():
		return
	if OS.has_feature("nothreads") or ResourceLoader.load_threaded_request(path) != OK:
		get_tree().change_scene_to_file(path)
		return
	for button in box.get_node("Buttons").get_children():
		button.disabled = true
	box.get_node("Version").text = "Loading"
	while ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		await get_tree().process_frame
	get_tree().change_scene_to_packed(ResourceLoader.load_threaded_get(path))

# Web pages that have a downloads folder beside them also offer the app for other systems, see README.md
const DOWNLOADS = "downloads/"
const PLATFORM_FEATURES = { "Android": "web_android", "Windows": "web_windows", "Linux": "web_linuxbsd", "macOS": "web_macos" }

func find_downloads():
	var request = HTTPRequest.new()
	# Browsers already unpack compressed answers
	request.accept_gzip = false
	add_child(request)
	if request.request(Browser.get_page_url(DOWNLOADS+"downloads.json")) != OK:
		return
	var answer = await request.request_completed
	request.queue_free()
	var list = JSON.parse_string(answer[3].get_string_from_utf8()) if answer[1] == 200 else null
	if !(list is Array) or list.is_empty():
		return
	# The system that runs the browser comes first
	list.sort_custom(func(a, b): return is_own_system(a) and !is_own_system(b))
	for download in list:
		var button = Button.new()
		button.text = "%s (%s)" % [ download.name, String.humanize_size(int(download.size)) ]
		button.size_flags_horizontal = SIZE_EXPAND_FILL
		button.mouse_filter = MOUSE_FILTER_PASS
		button.pressed.connect(func(): Browser.download(Browser.get_page_url(DOWNLOADS+str(download.file).get_file())))
		box.get_node("Downloads").add_child(button)
	box.get_node("Downloads").move_child(box.get_node("Downloads/Back"), -1)
	box.get_node("Buttons/Download").show()

static func is_own_system(download) -> bool:
	return OS.has_feature(PLATFORM_FEATURES.get(download.name, "web_other"))

func show_downloads(is_open: bool):
	box.get_node("Locations").visible = !is_open
	box.get_node("Buttons").visible = !is_open
	box.get_node("Downloads").visible = is_open

func show_help(is_open: bool):
	show_downloads(false)
	box.get_node("Locations").visible = !is_open
	box.get_node("Buttons").visible = !is_open
	box.get_node("Protection/Text").text = PROTECTION_HELP % Browser.get_host() if is_open else notice
	box.get_node("Protection/Help").visible = !is_open
	box.get_node("Protection/Copy").visible = is_open
	box.get_node("Protection/Back").visible = is_open

func _on_Copy_pressed():
	DisplayServer.clipboard_set(PROTECTION_SETTING % Browser.get_site_domain())
	box.get_node("Protection/Copy").text = "Copied"
