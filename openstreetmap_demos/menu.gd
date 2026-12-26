extends CenterContainer

const TouchControls = preload("res://openstreetmap_demos/touch_controls.gd")

func _ready():
	if TouchControls.is_phone():
		TouchControls.scale_interface(get_window())

func _on_Button_pressed(path):
	get_tree().change_scene_to_file(path)
