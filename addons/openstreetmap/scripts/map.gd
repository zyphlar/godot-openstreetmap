extends Node3D

const Bridges = preload("res://addons/openstreetmap/bridges.gd")
const Cuttings = preload("res://addons/openstreetmap/cuttings.gd")
const Horizon = preload("res://addons/openstreetmap/horizon.gd")
const FlatHorizon = preload("res://addons/openstreetmap/flat_horizon.gd")
const TRAFFIC = "res://addons/openstreetmap/traffic.tscn"

@export var tile_model: String = "res://addons/openstreetmap/tile3d.tscn"
@export_range(0,4) var size : int = 1
@export var map_objects: Array = []
# Rings of maps to download around the visible tiles, so that driving there needs no waiting
@export_range(1,4) var rings_ahead : int = 2
# Also builds the hidden tiles behind the closest borders, which takes more memory
@export var build_ahead : bool = true
# Hangs a large sign with the loading state above every tile, for debugging
@export var show_tile_states: bool = false
# Continues the hills into the distance when openstreetmap/terrain is on
@export var draw_horizon : bool = true

# Roads may change their height in between, and everything that stands on them has to follow
# Jumps to another place load all tiles around it at full speed, and games can hide and pause everything until that's done
signal loading_started
signal loading_finished
var is_loading = false
var loading_time = 0.0
# Tiles wait this many seconds for their neighbors, and visible tiles for the hidden ones
const NEIGHBOR_PATIENCE = 20.0
const HIDDEN_PATIENCE = 12.0
const MAX_JOBS = 3
var max_jobs = count_jobs()

signal redraw_started
signal redraw_finished

@onready var tile_class = load(tile_model)
# Tile coordinates of the scene origin, and loaded tiles follow when it changes
var reference_position = Vector2(0, 0) : set = set_reference_position
var x = null
var y = null
var tiles = []
# Position of the center in the scene
var center = Vector2.ZERO
# Average direction of the last movements, and shorter than 1 after turns and stops
var heading = Vector2.ZERO
const HEADING_DISTANCE = 60.0
# Points from the center tile to the borders that get their hidden tiles
var ahead = Vector2i.ONE
# Moves the road users when openstreetmap/traffic is on in the project settings
var traffic = null
var horizon = null

func _ready():
	if osm.traffic:
		traffic = load(TRAFFIC).instantiate()
		traffic.process_mode = PROCESS_MODE_PAUSABLE
		add_child(traffic)
	if draw_horizon:
		horizon = Horizon.new() if osm.terrain else FlatHorizon.new()
		horizon.map = self
		add_child(horizon)
	http.downloaded.connect(check_neighbors)
	for d in [ "user://tiles3d" ]+osm.STORAGE:
		if !DirAccess.dir_exists_absolute(d):
			DirAccess.make_dir_absolute(d)
	osm.remove_old_tiles()
	# Browsers without threads let every tile build its own meshes, one in each frame
	if !OS.has_feature("nothreads"):
		builder_sets.append(make_builders())

func make_builders() -> Array:
	var builders = [ ]
	for o in map_objects:
		var builder = o.instantiate()
		if builder.has_method("build"):
			builders.append(builder)
		else:
			builder.free()
	return builders

func _exit_tree():
	http.cancel()
	http.cancel_question()
	jobs.clear()
	http.downloaded.disconnect(check_neighbors)
	for job in running_jobs:
		job.is_canceled = true
		osm.leftovers.append_array(job.builders)
	for builders in builder_sets:
		osm.leftovers.append_array(builders)
	builder_sets = [ ]
	osm.is_busy()

# Tiles that wait for their data, and several of them load at a time behind a loading screen
var jobs = [ ]
var running_jobs = [ ]
# Every job borrows one of each map object that can build its mesh outside the main thread, and they never enter the scene
var builder_sets = [ ]

# Covers the visible tiles, and the hidden ones behind the closest borders
func is_needed(tile) -> bool:
	return is_in_view(tile.x, tile.y) or is_ahead(tile.x, tile.y)

func is_in_view(tile_x: int, tile_y: int) -> bool:
	return x != null and max(abs(tile_x-x), abs(tile_y-y)) <= size

func is_ahead(tile_x: int, tile_y: int) -> bool:
	if !build_ahead or x == null or is_in_view(tile_x, tile_y):
		return false
	return (tile_x == x+ahead.x*(size+1) and abs(tile_y-y) <= size) or (tile_y == y+ahead.y*(size+1) and abs(tile_x-x) <= size)

# Places whose tiles the map server converted, and this device only has to download them
var finished_places = { }
# Places whose tiles the map server converts soon, and browsers wait for them because they take much longer to do it themselves
var expected_places = { }
# Browsers convert the tiles after all when the server finishes nothing for this many milliseconds
const SERVER_PATIENCE = 30000
var progress_time = 0
# Tiles without data wait for the answer, because it tells where to get them
var is_asking = false
var question_time = 0
# The server goes on converting while people look at the loading screen, and these are milliseconds
const QUESTION_INTERVAL = 5000
const EXPECTED_INTERVAL = 2000

func is_expected(place: Vector2i) -> bool:
	return expected_places.has(place)

func is_waiting_for_server() -> bool:
	return tiles.any(func(t): return is_needed(t) and t.data.is_empty() and !is_finished(Vector2i(t.x, t.y)) and (is_loading or is_expected(Vector2i(t.x, t.y))))

func ask_for_finished_tiles():
	var rings = size+rings_ahead
	progress_time = Time.get_ticks_msec()
	question_time = progress_time
	is_asking = osm.map_server != "" and http.ask(osm.finished_list_url(x, y, rings), receive_answer.bind(Vector2i(x, y), rings))

func repeat_question():
	question_time = Time.get_ticks_msec()
	if !http.ask(osm.finished_list_url(x, y, size+rings_ahead), receive_answer.bind(Vector2i(x, y), size+rings_ahead)):
		receive_answer(null, Vector2i(x, y), size+rings_ahead)

func receive_answer(answer, place: Vector2i, rings: int):
	var is_useful = is_asking
	is_asking = false
	var width = 2*rings+1
	var states = str(answer.get("tiles", "")) if answer is Dictionary else ""
	# Downloads that wait for a region know more about it
	if answer is Dictionary and (answer.has("preparing") or !http.is_waiting()):
		http.set_preparation(answer.get("preparing"))
	if http.is_preparing():
		progress_time = Time.get_ticks_msec()
	var old_places = expected_places
	if answer is Dictionary:
		expected_places = { }
	for i in range(min(states.length(), width*width)):
		var tile = place+Vector2i(i%width-rings, i/width-rings)
		if states[i] == "1" and !finished_places.has(tile):
			finished_places[tile] = true
			progress_time = Time.get_ticks_msec()
			is_useful = true
		elif states[i] == "2" and OS.has_feature("web"):
			expected_places[tile] = true
	if Time.get_ticks_msec()-progress_time > SERVER_PATIENCE:
		expected_places = { }
	is_useful = is_useful or old_places.keys().any(func(tile): return !is_expected(tile))
	if !is_useful:
		return
	for t in tiles:
		if is_needed(t) and t.data.is_empty() and !running_jobs.any(func(job): return job.tile == t):
			t.resume_loading()
	plan_quiet_downloads()

func queue_job(job):
	if job.has("is_finished"):
		# Saves the work of converting a tile that still waits for its turn
		jobs = jobs.filter(func(other): return other.tile != job.tile or other.has("is_finished"))
	if !(jobs+running_jobs).any(func(other): return other.tile == job.tile and other.x == job.x and other.y == job.y):
		jobs.append(job)

func _process(delta):
	download_next()
	var finished = running_jobs.find_custom(func(job): return job.task == -1 or !osm.is_running(job.task))
	if finished != -1:
		var job = running_jobs.pop_at(finished)
		builder_sets.append(job.builders)
		job.tile.finish_job(job)
	jobs = jobs.filter(func(job): return is_needed(job.tile) and job.tile.x == job.x and job.tile.y == job.y)
	if jobs.is_empty():
		work_quietly()
	# Jobs of a scene that closed may still write the same files
	if osm.is_busy() and osm.tasks.size() > running_jobs.size():
		return
	while running_jobs.size() < get_max_jobs():
		var next = jobs.find_custom(func(job): return is_in_view(job.x, job.y) and is_ready(job))
		if next == -1:
			next = jobs.find_custom(is_ready)
		if next == -1:
			break
		start_job(jobs.pop_at(next))
	if Time.get_ticks_msec()-question_time > (QUESTION_INTERVAL if expected_places.is_empty() else EXPECTED_INTERVAL) and is_waiting_for_server():
		repeat_question()
	if is_loading:
		# The patience for neighbors starts when the server has a map at all
		if !http.is_preparing():
			loading_time += delta
		if is_loaded():
			is_loading = false
			quiet_downloads.append_array(later_downloads)
			later_downloads = [ ]
			loading_finished.emit()

func get_max_jobs() -> int:
	return max_jobs if is_loading else 1

# Godot counts at most two cores in browsers
static func count_jobs() -> int:
	if OS.has_feature("nothreads"):
		return 1
	var cores = OS.get_processor_count()
	if OS.has_feature("web"):
		cores = int(JavaScriptBridge.eval("navigator.hardwareConcurrency || 2", true))
	return clampi(cores-1, 1, MAX_JOBS)

func start_job(job):
	job.builders = builder_sets.pop_back() if !builder_sets.is_empty() or OS.has_feature("nothreads") else make_builders()
	if job.builders == null:
		job.builders = [ ]
	job.is_canceled = false
	job.task = -1
	running_jobs.append(job)
	# Tiles may be gone before their job ends, and their script stays
	var run = Callable(job.tile.get_script(), "run_job").bind(job)
	if OS.has_feature("nothreads"):
		run.call()
	else:
		job.task = osm.start_job(run, is_loading)

# Starts over when the center jumps again
func start_loading():
	loading_time = 0.0
	if !is_loading:
		is_loading = true
		loading_started.emit()

# Hidden tiles get some extra time, and new places without stored maps may take too long for them
func is_loaded() -> bool:
	if count_missing_tiles() > 0:
		visible_time = loading_time
		return false
	var is_done = jobs.is_empty() and running_jobs.is_empty() and unprepared_tiles.is_empty() and !is_expecting_maps()
	return is_done or loading_time-visible_time > HIDDEN_PATIENCE

# When the last visible tile arrived, in seconds of loading
var visible_time = 0.0

# Returns a number from 0 to 1 that counts maps and tiles
func get_loading_progress() -> float:
	var total = tiles_to_load()
	var maps = (2*(size+rings_ahead)+1)*(2*(size+rings_ahead)+1)
	var ready_tiles = tiles.filter(func(t): return is_needed(t) and !t.data.is_empty()).size()
	return clamp(0.25*(maps-quiet_downloads.size())/maps+0.75*ready_tiles/total, 0.0, 1.0)

func tiles_to_load() -> int:
	return (2*size+1)*(2*size+1)+(2*(2*size+1) if build_ahead else 0)

# Tiles that may have new neighbors, and maps that would be good to have
var unchecked_tiles = [ ]
var quiet_downloads = [ ]
# These wait until the loading screen is gone
var later_downloads = [ ]

# Counts the maps that came in since the scene started
var arrived_maps = 0

func check_neighbors(file = ""):
	arrived_maps += 1
	unchecked_tiles = tiles.duplicate()
	if x != null:
		plan_hidden_tiles()
	if horizon != null and http.is_picture_file(file):
		horizon.update()

# Does one small thing in a frame while no tile is waiting, because file access takes long on phones
func work_quietly():
	# Running jobs may still read the old map
	if !http.renewed.is_empty() and running_jobs.is_empty() and !is_loading:
		replace_map(http.renewed.pop_front())
	elif !unprepared_tiles.is_empty() and http.is_idle():
		prepare_tile(unprepared_tiles.pop_front())
	elif !unchecked_tiles.is_empty() and http.is_idle() and !http.is_downloading_quietly():
		# Comes last so that a tile only gets drawn again once for all of its new neighbors
		var t = unchecked_tiles.pop_back()
		if is_needed(t) and !t.data.is_empty() and osm.existing_neighbors(t.x, t.y) & ~t.data.neighbors != 0:
			t.refresh()

# Also goes on while a tile gets converted, and looks at one file in a frame
func download_next():
	while !quiet_downloads.is_empty() and http.can_download_quietly():
		look_for_map(quiet_downloads.pop_front())
		if quiet_downloads.is_empty():
			plan_hidden_tiles()
		if !is_loading:
			break

func look_for_map(next):
	if next.has("place"):
		look_for_finished_tile(next)
	elif !FileAccess.file_exists(next.file):
		http.download_quietly(next.url, next.file)
	elif osm.is_outdated(next.file):
		if is_loading:
			# Newer copies can wait until the game runs
			later_downloads.append(next)
		else:
			http.download_quietly(next.url, next.file)

func look_for_finished_tile(next):
	var place = next.place
	var is_stored = FileAccess.file_exists(next.file)
	if is_stored or osm.has_twm(place.x, place.y):
		var file = next.file if is_stored else osm.map_file(place.x, place.y)
		if FileAccess.file_exists(file) and !osm.is_outdated(file):
			return
	if is_loading and (is_stored or !(is_in_view(place.x, place.y) or is_ahead(place.x, place.y))):
		later_downloads.append(next)
	else:
		http.download_quietly(next.url, next.file)

# False when nothing is missing, and also after a failure stops the quiet downloads
func is_expecting_maps() -> bool:
	return http.is_downloading_quietly() or (!quiet_downloads.is_empty() and http.can_download_quietly())

func replace_map(renewed: Dictionary):
	osm.replace_map(renewed)
	if renewed.is_changed:
		for t in tiles:
			var is_replaced = !FileAccess.file_exists(osm.twm_file(t.x, t.y))
			if FileAccess.file_exists(osm.finished_file(t.x, t.y)):
				is_replaced = renewed.file == osm.finished_file(t.x, t.y)
			if is_replaced and is_needed(t) and !t.data.is_empty():
				t.refresh()

# Hidden tiles that may be able to start, and every arriving map gives them another chance
var unprepared_tiles = [ ]

func plan_hidden_tiles():
	unprepared_tiles = [ ]
	if build_ahead:
		for i in range(-size, size+1):
			unprepared_tiles.append(Vector2i(x+i, y+ahead.y*(size+1)))
			unprepared_tiles.append(Vector2i(x+ahead.x*(size+1), y+i))
		# Starts with those that the center moves to
		var middle = reference_position+center/osm.TILE_SIZE+2.0*heading-Vector2(0.5, 0.5)
		unprepared_tiles.sort_custom(func(a, b): return middle.distance_squared_to(a) < middle.distance_squared_to(b))

func prepare_tile(place: Vector2i):
	var tile = get_node_or_null(tile_name(place.x, place.y))
	if tile != null:
		# Tiles lose their downloads when the center moves
		if !http.is_downloading_quietly():
			tile.resume_loading()
	elif FileAccess.file_exists(osm.finished_file(place.x, place.y)) or (FileAccess.file_exists(osm.map_file(place.x, place.y)) and (quiet_downloads.is_empty() or osm.existing_neighbors(place.x, place.y) == osm.ALL_NEIGHBORS)):
		# Tiles that start after their neighbors arrived don't have to be converted again
		tile = get_free_tile()
		tile.hide()
		tile.set_tile(place.x, place.y)
		tile.set_center(center-Vector2(tile.position.x, tile.position.z))

static func tile_name(tile_x: int, tile_y: int) -> String:
	return "tile_3d_"+str(tile_x)+"_"+str(tile_y)

# Returns the tile that's farthest away when enough exist
func get_free_tile():
	var free_tiles = tiles.filter(func(t): return !is_needed(t))
	if !free_tiles.is_empty() and (!build_ahead or tiles.size() >= (2*size+1)*(2*size+3)):
		free_tiles.sort_custom(tile_order)
		return free_tiles.back()
	var tile = tile_class.instantiate()
	add_child(tile)
	tiles.append(tile)
	for o in map_objects:
		tile.add_child(o.instantiate())
	return tile

func is_finished(place: Vector2i) -> bool:
	return finished_places.has(place) or FileAccess.file_exists(osm.finished_file(place.x, place.y))

# Looks for newer copies of what's in view, and gets the rings around it ready for the next borders
func plan_quiet_downloads():
	quiet_downloads = [ ]
	later_downloads = [ ]
	if osm.map_server == "":
		return
	var rings = size+rings_ahead
	# A map that isn't available stops the downloads for a while, and finished tiles come first
	var maps = { }
	for ring in range(rings+1):
		for tile_x in range(x-ring, x+ring+1):
			for tile_y in range(y-ring, y+ring+1):
				if max(abs(tile_x-x), abs(tile_y-y)) != ring:
					continue
				var place = Vector2i(tile_x, tile_y)
				if is_finished(place):
					quiet_downloads.append({ url = osm.finished_url(tile_x, tile_y), file = osm.finished_file(tile_x, tile_y), place = place })
					continue
				if is_expected(place):
					continue
				# This device converts the others, and needs the maps of their neighbors
				for map in [ place ]+osm.NEIGHBORS.map(func(neighbor): return place+neighbor):
					if !maps.has(map) and max(abs(map.x-x), abs(map.y-y)) <= rings:
						maps[map] = { url = osm.map_url(map.x, map.y), file = osm.map_file(map.x, map.y) }
	quiet_downloads.append_array(maps.values())
	# Aircraft reach new land before its tiles are ready, and these pictures show it until then
	if horizon != null and is_loading:
		later_downloads.append_array(horizon.missing_downloads())
	elif horizon != null:
		quiet_downloads = horizon.missing_downloads()+quiet_downloads

func renew_areas(ids: Array):
	for id in ids:
		if !quiet_downloads.any(func(other): return other.file == osm.area_file(id)):
			quiet_downloads.append({ url = osm.area_url(id), file = osm.area_file(id) })

# Tiles need their neighbors, and only the one in the center doesn't wait for them while the game runs
func is_ready(job) -> bool:
	if job.has("is_finished"):
		return true
	if is_loading and loading_time < NEIGHBOR_PATIENCE and is_expecting_maps():
		# File access is slow, and only new maps change the answer
		if job.get("checked_maps", -1) != arrived_maps:
			job.checked_maps = arrived_maps
			job.has_neighbors = osm.existing_neighbors(job.x, job.y) == osm.ALL_NEIGHBORS
		return job.has_neighbors
	return http.is_idle() or (job.x == x and job.y == y)

func set_reference_position(p):
	reference_position = p
	if traffic != null:
		traffic.clear()
	for t in tiles:
		t.update_position()
	if horizon != null and x != null:
		horizon.update_position()

# Follows the heading, and picks the closest border while the center moves along it
func choose_ahead(place: Vector2):
	for axis in [ 0, 1 ]:
		var offset = heading[axis] if abs(heading[axis]) > 0.4 else place[axis]-0.5
		# Turning around in the middle of a tile must not build tiles all the time
		if abs(offset) > 0.08 and signf(offset) != ahead[axis]:
			ahead[axis] = int(signf(offset))
			if x != null:
				plan_hidden_tiles()

func tile_distance(t):
	return sqrt((t.x-x)*(t.x-x)+(t.y-y)*(t.y-y))

func tile_order(t1, t2):
	return tile_distance(t1) < tile_distance(t2)

func set_center(p):
	var step = p-center
	# Longer steps are jumps to another place
	if step.length() < HEADING_DISTANCE:
		heading = heading.lerp(step.normalized(), step.length()/HEADING_DISTANCE)
	center = p
	var map_pos = reference_position + p/osm.TILE_SIZE
	var _x = int(map_pos.x)
	var _y = int(map_pos.y)
	choose_ahead(map_pos-Vector2(_x, _y))
	if x != _x or y != _y:
		x = _x
		y = _y
		http.cancel()
		ask_for_finished_tiles()
		var needed_tiles = []
		for tile_x in range(x-size, x+size+1):
			for tile_y in range(y-size, y+size+1):
				var tile = get_node_or_null(tile_name(tile_x, tile_y))
				if tile == null:
					needed_tiles.append({ x = tile_x, y = tile_y })
				else:
					tile.resume_loading()
		needed_tiles.sort_custom(tile_order)
		var is_jump = needed_tiles.size() == (2*size+1)*(2*size+1)
		for t in needed_tiles:
			get_free_tile().set_tile(t.x, t.y)
		for t in tiles:
			t.visible = is_in_view(t.x, t.y)
		check_neighbors()
		if horizon != null:
			horizon.update()
		if !is_asking:
			plan_quiet_downloads()
		if is_jump:
			start_loading()
	for t in tiles:
		t.set_center(p-Vector2(t.position.x, t.position.z))

# Returns how many of the visible tiles still have no data
func count_missing_tiles() -> int:
	return tiles.filter(func(t): return t.is_visible() and t.data.is_empty()).size()

# True while there's no map below the center
func is_center_missing() -> bool:
	return tiles.any(func(t): return t.is_visible() and t.x == x and t.y == y and t.data.is_empty())

# Ask this before something falls to the ground at a position in the scene, because it falls through everywhere else
func is_solid_at(p: Vector2) -> bool:
	var place = (reference_position+p/osm.TILE_SIZE).floor()
	return tiles.any(func(t): return t.x == int(place.x) and t.y == int(place.y) and t.is_solid())

# Garages on a slope have a floor in place of the ground
static func _ground_of(tile, local: Vector2) -> float:
	for garage in tile.data.road_network.garages if tile.data.has("road_network") else [ ]:
		if garage.is_level and Geometry2D.is_point_in_polygon(local, garage.outline):
			return garage.bottom
	return tile.data.terrain.ground_at(local)

# Returns the height of the ground at a position in the scene, and zero while its tile still loads
func ground_at(p: Vector2) -> float:
	var place = (reference_position+p/osm.TILE_SIZE).floor()
	for t in tiles:
		if t.x == int(place.x) and t.y == int(place.y) and t.data.has("terrain"):
			return _ground_of(t, p-Vector2(t.position.x, t.position.z))
	return 0.0

# Returns the height of the lowest floor at a position in the scene, which may be a tunnel below a hill
func lowest_at(p: Vector2) -> float:
	var height = height_at(p, true)
	return height if height != null else 0.0

# Raised roads belong to the tile where they start, and this far beyond it nobody looks for them. Measured in units
const DECK_REACH = 100.0

# Returns the height of the top road at a position in the scene, or null while its tile still loads
func height_at(p: Vector2, wants_lowest: bool = false):
	var place = (reference_position+p/osm.TILE_SIZE).floor()
	var height = -INF
	# Lower than zero where a street comes down to a tunnel
	var ground = 0.0
	var is_loaded = false
	for t in tiles:
		if !t.is_visible() or !t.data.has("road_network"):
			continue
		var local = p-Vector2(t.position.x, t.position.z)
		if t.x == int(place.x) and t.y == int(place.y):
			is_loaded = true
			ground = _ground_of(t, local)
	for t in tiles if is_loaded else [ ]:
		if !t.is_visible() or !t.data.has("road_network"):
			continue
		var local = p-Vector2(t.position.x, t.position.z)
		for deck in t.get_decks(local) if Rect2(Vector2.ZERO, osm.TILE_SIZE*Vector2.ONE).grow(DECK_REACH).has_point(local) else [ ]:
			var corners = Bridges.corners(deck, 0.0).map(func(corner): return corner+Vector3(0, t.data.terrain.ground_at(Vector2(corner.x, corner.z)), 0))
			for triangle in [ [ 0, 1, 3 ], [ 0, 3, 2 ] ]:
				var hit = Geometry3D.ray_intersects_triangle(Vector3(local.x, 10000, local.y), Vector3.DOWN, corners[triangle[0]], corners[triangle[1]], corners[triangle[2]])
				if hit != null and Cuttings.is_cut(deck.heights):
					ground = ground if deck.get("is_covered", false) and !wants_lowest else min(ground, hit.y)
				elif hit != null:
					height = max(height, hit.y)
	return null if !is_loaded else ground if wants_lowest else max(height, ground)

# Every tile keeps a viewport of its own, because reading a picture back from the graphics card takes long on phones
func generate_ground_texture(o):
	var generator = o.get_node_or_null("GroundTextureGenerator")
	if generator == null:
		generator = $GroundTextureGenerator.duplicate()
		o.add_child(generator)
	var data = o.data
	generator.get_node("DrawGround").data = data
	generator.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	if is_instance_valid(o) and is_same(o.data, data):
		o.set_ground_texture(generator.get_texture())
		o.is_drawn = true
		o.show_ground(true)
		if horizon != null and x != null:
			horizon.update_drawn()
