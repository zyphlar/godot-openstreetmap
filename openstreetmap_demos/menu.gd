extends CenterContainer

const TouchControls = preload("res://openstreetmap_demos/touch_controls.gd")
const DemoInterface = preload("res://openstreetmap_demos/demo_interface.gd")

func _ready():
	if TouchControls.is_phone():
		TouchControls.scale_interface(get_window())
		theme = TouchControls.get_phone_theme()

func _process(_delta):
	$VBoxContainer/FullScreen.visible = DemoInterface.can_fill_screen()

func _on_FullScreen_pressed():
	DemoInterface.fill_screen()

func _on_Button_pressed(path):
	get_tree().change_scene_to_file(path)
