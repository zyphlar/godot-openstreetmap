extends Node

# Converts one tile for every line of JSON from the map server, and answers with a line that starts with @

func _ready():
	for folder in [ "user://tiles3d" ]+osm.STORAGE:
		DirAccess.make_dir_recursive_absolute(folder)
	answer({ format = osm.finished_format(), maps = ProjectSettings.globalize_path(osm.STORAGE[1]) })
	while true:
		var line = OS.read_string_from_stdin(65536)
		if line.is_empty():
			break
		answer(convert_tile(JSON.parse_string(line)))
	get_tree().quit()

func answer(content: Dictionary):
	print("@"+JSON.stringify(content))

# The server puts the maps in place first, and an answer with areas asks for more of them
func convert_tile(job) -> Dictionary:
	osm.forget_maps(job.new_files, job.is_changed)
	var x = int(job.x)
	var y = int(job.y)
	var file = osm.map_file(x, y)
	if !osm.is_valid(file):
		return { }
	var areas = osm.Areas.incomplete_relations(osm.read_map(file, x, y).relations, osm.read_map(file, x, y).ways)
	if areas.any(func(id): return !FileAccess.file_exists(osm.area_file(id))):
		return { areas = areas }
	return { areas = areas, is_done = osm.gen_twm(file, job.output, x, y) == true }
