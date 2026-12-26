@tool
extends RefCounted

# Finds the settings that differ between installations, and env.example lists them

const FILE = "res://.env"
const EXPORTED_FILE = "res://map_server.txt"
const MAP_SERVER = "MAP_SERVER_URL"

# Looks at the environment, the .env file, the exported address and the project setting in this order
static func map_server() -> String:
	var url = OS.get_environment(MAP_SERVER)
	if url == "" and FileAccess.file_exists(FILE):
		url = parse(FileAccess.get_file_as_string(FILE)).get(MAP_SERVER, "")
	if url == "" and FileAccess.file_exists(EXPORTED_FILE):
		url = FileAccess.get_file_as_string(EXPORTED_FILE).strip_edges()
	return url if url != "" else ProjectSettings.get_setting("openstreetmap/map_server", "")

# Returns the values of lines like NAME=value, which may have quotes
static func parse(text: String) -> Dictionary:
	var result = { }
	for line in text.split("\n"):
		line = line.strip_edges().trim_prefix("export ")
		var at = line.find("=")
		if at > 0 and !line.begins_with("#"):
			var value = line.substr(at+1).strip_edges()
			if value.length() > 1 and value[0] == value[-1] and value[0] in [ "\"", "'" ]:
				value = value.substr(1, value.length()-2)
			result[line.left(at).strip_edges()] = value
	return result
