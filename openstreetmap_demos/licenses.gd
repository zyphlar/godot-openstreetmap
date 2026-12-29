extends PanelContainer

# Shows who made the parts of the app. Add new sources here and in the credits of README.md

signal closed

const CREDITS = """Godot OpenStreetMap
Under the MIT License below. The car, traffic, trains, aircraft, bicycles, signs, buildings and roads are made by its code, and the scripts in its asset_scripts folder made the sounds and most textures.

Map data
© OpenStreetMap contributors, under the Open Database License, openstreetmap.org/copyright

Elevation
Terrain Tiles by Mapzen on Amazon Web Services, with the credits at github.com/tilezen/joerd/blob/master/docs/attribution.md

Trees and plants
Low-poly foliage by EugeneKiver, blendswap.com/blend/7131, CC0 1.0

Person
Animated Human by Quaternius, quaternius.com, CC0 1.0

Dry grass, house walls and doors
OpenStreetMap Texture Library by Marek Strassenburg-Kleciak, public domain

Icon
Godot logo by Andrea Calabró, CC BY 4.0, creativecommons.org/licenses/by/4.0

Lanes
Based on osm2streets by the A/B Street contributors, Apache License 2.0

Buildings
Based on OSM2World by the OSM2World contributors, MIT License

Certificates
Mozilla, extracted by the curl project, MPL 2.0, mozilla.org/MPL/2.0

Names and colors of gas stations belong to their owners, and only show what the map says."""
# The openstreetmap plugin puts these into exported apps
const FILES = [
	[ "License of Godot OpenStreetMap", "res://LICENSE" ],
	[ "License of OSM2World", "res://addons/openstreetmap/thirdparty/osm2world/LICENSE" ], [ "Changes to OSM2World", "res://addons/openstreetmap/thirdparty/osm2world/NOTICE.md" ],
	[ "License of osm2streets", "res://addons/openstreetmap/thirdparty/osm2lanes/LICENSE" ], [ "Changes to osm2streets", "res://addons/openstreetmap/thirdparty/osm2lanes/NOTICE.md" ],
]

func _init():
	set_anchors_preset(PRESET_FULL_RECT)
	add_theme_stylebox_override("panel", make_background())
	var column = VBoxContainer.new()
	add_child(column)
	var text = RichTextLabel.new()
	text.size_flags_vertical = SIZE_EXPAND_FILL
	text.selection_enabled = !DisplayServer.is_touchscreen_available()
	text.text = get_text()
	column.add_child(text)
	var button = Button.new()
	button.text = "Back"
	button.size_flags_horizontal = SIZE_SHRINK_CENTER
	button.custom_minimum_size.x = 200
	button.pressed.connect(close)
	column.add_child(button)

static func make_background() -> StyleBox:
	var result = StyleBoxFlat.new()
	result.bg_color = Color(0.12, 0.13, 0.15)
	result.set_content_margin_all(12)
	return result

func _unhandled_key_input(event):
	if event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()

func close():
	closed.emit()
	queue_free()

static func get_text() -> String:
	var parts = [ CREDITS ]
	for file in FILES:
		if FileAccess.file_exists(file[1]):
			parts.append(file[0]+"\n\n"+FileAccess.get_file_as_string(file[1]).strip_edges())
	parts.append("This app uses Godot Engine, available under the following license, godotengine.org/license\n\n"+Engine.get_license_text().strip_edges())
	var components = Engine.get_copyright_info().map(func(component):
		var owners = { }
		var licenses = { }
		for part in component.parts:
			licenses[part.license] = true
			for owner in part.copyright:
				owners[owner] = true
		return component.name+"\n© "+"\n© ".join(owners.keys())+"\n"+", ".join(licenses.keys()))
	parts.append("Godot Engine contains these parts\n\n"+"\n\n".join(components))
	return "\n\n\n".join(parts)
