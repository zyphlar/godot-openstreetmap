extends Node3D

const Bridges = preload("res://addons/openstreetmap/bridges.gd")
const Browser = preload("res://addons/openstreetmap/scripts/browser.gd")

@export var tile_model: String = "res://addons/openstreetmap/tile3d.tscn"
@export_range(0,4) var size : int = 1
@export var map_objects: Array = []
# Hangs a large sign with the loading state above every tile, for debugging
@export var show_tile_states: bool = false

# Roads may change their height in between, and everything that stands on them has to follow
signal redraw_started
signal redraw_finished

@onready var tile_class = load(tile_model)
# Tile coordinates of the scene origin, and loaded tiles follow when it changes
var reference_position = Vector2(0, 0) : set = set_reference_position
var x = null
var y = null
var tiles = []

func _ready():
	for d in [ "user://tiles3d", "user://tiles3d/osm", "user://tiles3d/twm" ]:
		if !DirAccess.dir_exists_absolute(d):
			DirAccess.make_dir_absolute(d)
	# Browsers without threads let every tile build its own meshes, one in each frame
	if !OS.has_feature("nothreads"):
		for o in map_objects:
			var builder = o.instantiate()
			if builder.has_method("build"):
				builders.append(builder)
			else:
				builder.free()

func _exit_tree():
	http.cancel()
	jobs.clear()
	if running_job != null:
		running_job.is_canceled = true
	osm.leftovers.append_array(builders)
	builders = [ ]
	osm.is_busy()

# Tiles that wait for their data, and one of them loads at a time
var jobs = [ ]
var running_job = null
# One of each map object that can build its mesh outside the main thread, and they never enter the scene
var builders = [ ]

func queue_job(job):
	if !(jobs+[ running_job ]).any(func(other): return other != null and other.tile == job.tile and other.x == job.x and other.y == job.y):
		jobs.append(job)

func _process(_delta):
	if osm.is_busy():
		return
	if running_job != null:
		var job = running_job
		running_job = null
		job.tile.finish_job(job)
	jobs = jobs.filter(func(job): return job.tile.is_visible() and job.tile.x == job.x and job.tile.y == job.y)
	if jobs.is_empty() and http.is_idle():
		for t in tiles:
			if t.is_visible() and !t.data.is_empty() and osm.existing_neighbors(t.x, t.y) & ~t.data.neighbors != 0:
				t.refresh()
	var next = jobs.find_custom(is_ready)
	if next != -1:
		running_job = jobs.pop_at(next)
		running_job.builders = builders
		running_job.is_canceled = false
		# Tiles may be gone before their job ends, and their script stays
		var run = Callable(running_job.tile.get_script(), "run_job").bind(running_job)
		if OS.has_feature("nothreads"):
			run.call()
		else:
			osm.start_job(run)

# Tiles with bridges need their neighbors, and only the one in the center doesn't wait for them
func is_ready(job) -> bool:
	return http.is_idle() or (job.x == x and job.y == y) or !osm.is_near_bridges(job.x, job.y)

func set_reference_position(p):
	reference_position = p
	for t in tiles:
		t.update_position()

func tile_distance(t):
	return sqrt((t.x-x)*(t.x-x)+(t.y-y)*(t.y-y))

func tile_order(t1, t2):
	return tile_distance(t1) < tile_distance(t2)

func set_center(p):
	var map_pos = reference_position + p/osm.TILE_SIZE
	var _x = int(map_pos.x)
	var _y = int(map_pos.y)
	if x != _x or y != _y:
		x = _x
		y = _y
		http.cancel()
		for t in tiles:
			t.hide()
		var needed_tiles = []
		for __x in range(2*size+1):
			for __y in range(2*size+1):
				var t = { x=int(x+__x-size), y=int(y+__y-size) }
				var name = "tile_3d_"+str(t.x)+"_"+str(t.y)
				if has_node(name):
					get_node(name).show()
					get_node(name).resume_loading()
				else:
					needed_tiles.append(t)
		var free_tiles = []
		for t in tiles:
			if !t.is_visible():
				free_tiles.append(t)
		needed_tiles.sort_custom(tile_order)
		for t in needed_tiles:
			var tile
			if free_tiles.is_empty():
				tile = tile_class.instantiate()
				add_child(tile)
				tiles.append(tile)
				for o in map_objects:
					tile.add_child(o.instantiate())
			else:
				tile = free_tiles.back()
				free_tiles.pop_back()
			tile.set_tile(t.x, t.y)
			tile.show()
	for t in tiles:
		t.set_center(p-Vector2(t.position.x, t.position.z))

# Returns how many of the visible tiles still have no data
func count_missing_tiles() -> int:
	return tiles.filter(func(t): return t.is_visible() and t.data.is_empty()).size()

# Returns the height of the top road at a position in the scene, or null while its tile still loads
func height_at(p: Vector2):
	var place = (reference_position+p/osm.TILE_SIZE).floor()
	var height = 0.0
	var is_loaded = false
	for t in tiles:
		if !t.is_visible() or !t.data.has("road_network"):
			continue
		is_loaded = is_loaded or (t.x == int(place.x) and t.y == int(place.y))
		var local = p-Vector2(t.position.x, t.position.z)
		for deck in Bridges.all_decks(t.data.road_network):
			var corners = Bridges.corners(deck, 0.0)
			for triangle in [ [ 0, 1, 3 ], [ 0, 3, 2 ] ]:
				var hit = Geometry3D.ray_intersects_triangle(Vector3(local.x, 1000, local.y), Vector3.DOWN, corners[triangle[0]], corners[triangle[1]], corners[triangle[2]])
				if hit != null:
					height = max(height, hit.y)
	return height if is_loaded else null

var ground_texture_queue = []

func generate_ground_texture(o):
	if Browser.hides_graphics():
		show_live_ground_texture(o)
		return
	ground_texture_queue.append(o)
	if ground_texture_queue.size() == 1:
		while !ground_texture_queue.is_empty():
			var object = ground_texture_queue.front()
			$GroundTextureGenerator.render_target_update_mode = SubViewport.UPDATE_ALWAYS
			$GroundTextureGenerator/DrawGround.data = object.data
			await get_tree().process_frame # await get_tree().idle_frame
			await get_tree().process_frame
			$GroundTextureGenerator.render_target_update_mode = SubViewport.UPDATE_DISABLED
			var viewport_texture = $GroundTextureGenerator.get_texture()
			var image = viewport_texture.get_image()
			image.generate_mipmaps()
			var target_texture = ImageTexture.create_from_image(image)
			object.set_ground_texture(target_texture)
			ground_texture_queue.pop_front()

# Protected browsers don't let anyone read the picture back, and their tiles keep a viewport each without mipmaps
func show_live_ground_texture(o):
	var generator = o.get_node_or_null("GroundTextureGenerator")
	if generator == null:
		generator = $GroundTextureGenerator.duplicate()
		o.add_child(generator)
	generator.get_node("DrawGround").data = o.data
	generator.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	o.set_ground_texture(generator.get_texture())
