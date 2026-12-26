@tool
extends EditorExportPlugin

# Adds the map server address to exported apps, and everything else in the .env file stays out of them

const EnvFile = preload("res://addons/openstreetmap/scripts/env_file.gd")

func _get_name() -> String:
	return "OpenStreetMapSettings"

func _export_begin(_features, _is_debug, _path, _flags):
	var url = EnvFile.map_server()
	if url == "":
		push_warning("The exported app won't have maps because no map server is set, see README.md")
	add_file(EnvFile.EXPORTED_FILE, url.to_utf8_buffer(), false)
