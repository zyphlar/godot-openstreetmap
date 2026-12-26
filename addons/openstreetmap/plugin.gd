@tool
extends EditorPlugin

const ExportSettings = preload("res://addons/openstreetmap/scripts/export_settings.gd")

var export_settings = ExportSettings.new()

func _enter_tree():
	add_export_plugin(export_settings)

func _exit_tree():
	remove_export_plugin(export_settings)
