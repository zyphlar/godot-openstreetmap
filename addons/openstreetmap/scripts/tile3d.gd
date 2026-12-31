extends Node3D

var x
var y
var osm_x
var osm_y

var data = {}

const Bridges = preload("res://addons/openstreetmap/bridges.gd")
const Terrain = preload("res://addons/openstreetmap/terrain.gd")
const DrawGround = preload("res://addons/openstreetmap/draw_ground.gd")
const TrafficLanes = preload("res://addons/openstreetmap/traffic_lanes.gd")

var render_to_texture

var trees_positions = []

# Tells whether the ground of this place has its colors. The simple ground of horizon.gd stays visible until then
var is_drawn = false

const WATER_HEIGHT  = 0.02
const ROAD_HEIGHT  = 0.04
const GRASS_HEIGHT = 0.06

const OSM_SIZE = 1

const SPLAT_GROUND = true
const SPLAT_SIZE   = 512

const MULTIMESH_COUNT = 0

func set_state(s):
	call_deferred("do_set_state", s)

func do_set_state(s):
	for c in get_node("State").get_children():
		if s == c.get_name() and get_parent().show_tile_states:
			c.show()
		else:
			c.hide()

func set_tile(_x, _y):
	if x == _x && y == _y:
		return
	x = _x
	y = _y
	osm_x = int(x/OSM_SIZE)*OSM_SIZE
	osm_y = int(y/OSM_SIZE)*OSM_SIZE
	data = {}
	is_drawn = false
	clear_objects()
	update_position()
	set_name("tile_3d_"+str(x)+"_"+str(y))
	resume_loading()

# Reused tiles must not show their previous place while the new one loads
func clear_objects():
	for c in get_children():
		if c.has_method("clear"):
			c.clear()
		elif c.has_method("update_data"):
			c.hide()
	set_ground_texture(null)

func update_position():
	var rp = get_parent().reference_position
	set_position(osm.TILE_SIZE*Vector3(x-rp.x, 0, y-rp.y))
	reset_physics_interpolation()

# Call this after cancelling downloads, and tiles that already have data will ignore it
func resume_loading():
	if !data.is_empty():
		return
	var twm_file_name = osm.twm_file(x, y)
	var osm_file_name = osm.map_file(osm_x, osm_y)
	update_tile(twm_file_name, osm_file_name)

# Called again after every download until nothing is missing
func update_tile(twm_file_name, osm_file_name):
	var finished_file = osm.finished_file(x, y)
	if FileAccess.file_exists(finished_file):
		set_state("Waiting")
		get_parent().queue_job(make_finished_job())
		return
	if !osm.has_twm(x, y) or !FileAccess.file_exists(osm_file_name):
		if get_parent().is_asking:
			# The map calls resume_loading after the answer
			set_state("Waiting")
			return
		if get_parent().finished_places.has(Vector2i(x, y)) and !http.failed.has(finished_file):
			set_state("Downloading")
			http.download(osm.finished_url(x, y), finished_file, self, "update_tile", [twm_file_name, osm_file_name], true)
			return
	if !FileAccess.file_exists(osm_file_name):
		if get_parent().is_expected(Vector2i(x, y)):
			# The map calls resume_loading when the server is done
			set_state("Waiting")
			return
		set_state("Downloading")
		http.download(osm.map_url(osm_x, osm_y), osm_file_name, self, "update_tile", [twm_file_name, osm_file_name])
		return
	set_state("Waiting")
	get_parent().queue_job({ tile = self, x = x, y = y, osm_x = osm_x, osm_y = osm_y, twm_file_name = twm_file_name, osm_file_name = osm_file_name, failed = http.failed.duplicate() })

func make_finished_job() -> Dictionary:
	return { tile = self, x = x, y = y, twm_file_name = osm.finished_file(x, y), is_finished = true }

# Call this when maps of neighbors arrived after the tile was drawn, because bridges reach across the border
func refresh():
	if FileAccess.file_exists(osm.finished_file(x, y)):
		var job = make_finished_job()
		job.old_data = data
		get_parent().queue_job(job)
		return
	var twm_file_name = osm.twm_file(x, y)
	get_parent().queue_job({ tile = self, x = x, y = y, osm_x = osm_x, osm_y = osm_y, twm_file_name = twm_file_name, osm_file_name = osm.map_file(osm_x, osm_y), old_data = data })

# Runs outside the main thread, and several of these may run at the same time
static func run_job(job):
	var is_complete = true
	var is_finished = job.has("is_finished")
	job.neighbors = osm.ALL_NEIGHBORS if is_finished else osm.existing_neighbors(job.x, job.y)
	var is_current = is_finished or osm.is_twm_current(job.twm_file_name, job.x, job.y)
	var content = null
	if is_finished:
		content = osm.read_file(job.twm_file_name)
		if !osm.is_finished_tile(content):
			DirAccess.remove_absolute(job.twm_file_name)
			return
	elif job.has("old_data"):
		if is_current:
			return
		is_complete = osm.gen_twm(job.osm_file_name, job.twm_file_name, job.x, job.y)
	elif !is_current:
		if !osm.is_valid(job.osm_file_name):
			return
		job.downloads = osm.missing_downloads(job.osm_file_name, job.osm_x, job.osm_y).filter(func(download): return !job.failed.has(download.file))
		if !job.downloads.is_empty():
			return
		is_complete = osm.gen_twm(job.osm_file_name, job.twm_file_name, job.x, job.y)
	job.data = read_twm(job.twm_file_name, content)
	if !is_complete:
		DirAccess.remove_absolute(job.twm_file_name)
	if osm.traffic:
		job.data.traffic = TrafficLanes.build(job.data.road_network)
	job.data.railways = TrafficLanes.build_rails(job.data.road_network)
	job.data.ground = DrawGround.build(job.data)
	job.built = { }
	for builder in job.builders:
		if job.is_canceled:
			return
		job.built[builder.scene_file_path] = make_built(job.data, builder)

static func make_built(new_data: Dictionary, builder: Node):
	var ready_meshes = load("res://addons/openstreetmap/ready_meshes.gd")
	return ready_meshes.restore(new_data, builder) if ready_meshes.has(new_data, builder) else builder.build(new_data)

# Tiles that moved on to another place ignore the job
func finish_job(job):
	if job.x != x or job.y != y:
		return
	if job.has("old_data"):
		if is_same(job.old_data, data):
			data.neighbors = job.neighbors
			if job.has("data"):
				get_parent().redraw_started.emit()
				show_data(job.data, job.built)
				get_parent().redraw_finished.emit()
	elif !data.is_empty():
		return
	elif job.has("data"):
		show_data(job.data, job.built)
	elif !job.has("downloads"):
		# The stored map or finished tile was damaged, and the check deleted it
		resume_loading()
	else:
		set_state("Downloading")
		http.download(job.downloads[0].url, job.downloads[0].file, self, "update_tile", [job.twm_file_name, job.osm_file_name], true)

# Pass the content of the file when it's in memory already
static func read_twm(twm_file_name, content = null) -> Dictionary:
	var result = {}
	var file = StreamPeerBuffer.new()
	file.data_array = osm.read_file(twm_file_name) if content == null else content
	# Skips the id, the version and the building setting
	file.seek(4)
	result.neighbors = file.get_u8()
	result.buildings = file.get_var()
	# Grass and water
	result.merge(file.get_var())
	result.road_network = file.get_var()
	result.roads = result.road_network.outlines
	for object_type in [ "trees", "traffic_lights", "postboxes", "fountains" ]:
		var object_count = file.get_u16()
		var positions_list = PackedVector2Array()
		for i in range(object_count):
			var ox = file.get_float()
			var oy = file.get_float()
			positions_list.append(Vector2(ox, oy))
		result[object_type] = positions_list
	result.artworks = file.get_var()
	# Outlines of rivers and lakes that have a file of their own
	result.areas = file.get_var()
	result.terrain = Terrain.new(Vector2i.ZERO, osm.TILE_SIZE, Callable())
	result.terrain.grid = file.get_var()
	if !result.terrain.grid.is_empty():
		for piece in result.road_network.pieces+result.road_network.tracks:
			piece.terrain = result.terrain
	# Only the map server adds these
	if file.get_position() < file.get_size():
		result.meshes = file.get_var()
	return result

# Draws one map object per frame, and starts with those that cars and people stand on. Loading screens get the whole tile at once
func show_data(new_data, built_objects = { }):
	data = new_data
	set_state("Loading")
	var objects = get_children().filter(func(c): return c.has_method("update_data"))
	var get_rank = func(c): return 0 if c is CollisionObject3D else 1 if c.has_method("set_ground_texture") else 2
	objects.sort_custom(func(a, b): return get_rank.call(a) < get_rank.call(b))
	var has_texture = false
	for c in objects:
		if get_rank.call(c) == 2 and !has_texture:
			has_texture = true
			get_parent().generate_ground_texture(self)
		if get_rank.call(c) != 1:
			c.show()
		if c.has_method("set_terrain"):
			c.set_terrain(data.terrain)
		if built_objects.has(c.scene_file_path):
			c.show_built(built_objects[c.scene_file_path])
		elif c.has_method("build"):
			c.show_built(make_built(data, c))
		else:
			c.update_data(data)
		if !(c is CollisionObject3D) and !get_parent().is_loading:
			await get_tree().process_frame
			if !is_same(data, new_data) or !is_inside_tree():
				return
	data.erase("meshes")
	if !has_texture:
		get_parent().generate_ground_texture(self)
	if !FileAccess.file_exists(osm.finished_file(x, y)):
		get_parent().renew_areas(data.areas)
	set_state("Ready")

# Returns the decks of raised roads around a place, and sorts all of them when somebody asks for the first time
func get_decks(place: Vector2) -> Array:
	if !data.has("deck_grid"):
		data.deck_grid = Bridges.deck_grid(data.road_network)
	return data.deck_grid.get(Vector2i((place/Bridges.CELL).floor()), [ ])

func set_ground_texture(t):
	for c in get_children():
		if c.has_method("set_ground_texture"):
			c.set_ground_texture(t)

func show_ground(is_shown: bool):
	for c in get_children():
		if c.has_method("set_ground_texture"):
			c.visible = is_shown

func set_center(p):
	for c in get_children():
		if c.has_method("set_center"):
			c.set_center(p)

# Only tiles close to the center are solid, and everything on the others needs to stay frozen
func is_solid() -> bool:
	return !data.is_empty() and get_children().all(func(c): return !("waiting" in c) or c.waiting.is_empty())

func fill_multimesh(array, parent, mesh):
	var multimesh_instance = MultiMeshInstance3D.new()
	parent.add_child(multimesh_instance)
	var identity = Transform3D(Quaternion(Vector3(0, 1, 0), 0))
	var multimesh = MultiMesh.new()
	multimesh.set_mesh(mesh)
	multimesh.set_instance_count(array.size())
	for i in range(array.size()):
		var instance_transform = identity.translated(array[i]).rotated(Vector3(0, 1, 0), i)
		multimesh.set_instance_transform(i, instance_transform)
	multimesh.set_aabb(AABB(Vector3(0, 0, 0), Vector3(osm.TILE_SIZE, 1, osm.TILE_SIZE)))
	multimesh_instance.set_multimesh(multimesh)

func _on_Viewport_tree_exiting():
	print("Viewport exits tree")
