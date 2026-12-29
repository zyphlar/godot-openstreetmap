@tool
extends EditorExportPlugin

# Adds the map server address and the licenses to exported apps, and everything else in the .env file stays out of them

const EnvFile = preload("res://addons/openstreetmap/scripts/env_file.gd")

# Apps have to show or contain these
const LICENSES = [
	"res://LICENSE",
	"res://addons/openstreetmap/thirdparty/osm2world/LICENSE", "res://addons/openstreetmap/thirdparty/osm2world/NOTICE.md",
	"res://addons/openstreetmap/thirdparty/osm2lanes/LICENSE", "res://addons/openstreetmap/thirdparty/osm2lanes/NOTICE.md",
]

func _get_name() -> String:
	return "OpenStreetMapSettings"

func _export_begin(_features, _is_debug, _path, _flags):
	var url = EnvFile.map_server()
	if url == "":
		push_warning("The exported app won't have maps because no map server is set, see README.md")
	add_file(EnvFile.EXPORTED_FILE, url.to_utf8_buffer(), false)
	for file in LICENSES:
		if FileAccess.file_exists(file):
			add_file(file, FileAccess.get_file_as_bytes(file), false)
