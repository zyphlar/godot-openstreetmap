extends Node

const ZOOM = 16
const TILE_SIZE = 256 * 156412.0 / (1 << ZOOM)

const TWM_ID      = 7938
# Increase this whenever the tile layout changes and cached tiles will be rebuilt
const TWM_VERSION = 57

# White with zero alpha marks a building part that has no color or material in OSM
const UNKNOWN_COLOR = Color(1, 1, 1, 0)

# CSS values for names that Godot maps to different X11 shades
const CSS_COLORS = {
	"gray": Color.WEB_GRAY,
	"green": Color.WEB_GREEN,
	"maroon": Color.WEB_MAROON,
	"purple": Color.WEB_PURPLE,
}

# Kinds of materials that look different, in the order that building_tint.gdshaderinc expects
const MATERIAL_KINDS = [ "", "brick", "stone", "wood", "metal", "glass", "concrete", "smooth", "tiles", "plants" ]

# The kind of every OSM material, and a typical color for buildings without a color tag
const MATERIALS = {
	"adobe": [ "smooth", Color("c09a6b") ],
	"aluminium": [ "metal", Color("c3c7ca") ],
	"asphalt": [ "smooth", Color("4a4a4a") ],
	"asphalt_shingle": [ "tiles", Color("5c5a58") ],
	"bamboo": [ "wood", Color("b99f5f") ],
	"brick": [ "brick", Color("a8553a") ],
	"cement_block": [ "stone", Color("a9a59d") ],
	"clay": [ "smooth", Color("b9875f") ],
	"concrete": [ "concrete", Color("b0aca4") ],
	"copper": [ "metal", Color("6fa58d") ],
	"eternit": [ "tiles", Color("9a9a96") ],
	"glass": [ "glass", Color("9fc0d0") ],
	"granite": [ "stone", Color("8f8a88") ],
	"grass": [ "plants", Color("6f8f4a") ],
	"gravel": [ "smooth", Color("8d8880") ],
	"limestone": [ "stone", Color("d8ccb0") ],
	"log": [ "wood", Color("7d5836") ],
	"marble": [ "smooth", Color("ece9e2") ],
	"masonry": [ "stone", Color("a59c8c") ],
	"metal": [ "metal", Color("a5a9ad") ],
	"metal_plates": [ "metal", Color("a5a9ad") ],
	"metal_sheet": [ "metal", Color("a5a9ad") ],
	"mirror": [ "glass", Color("a9b7c2") ],
	"mud": [ "smooth", Color("8f6b48") ],
	"plants": [ "plants", Color("6f8f4a") ],
	"plaster": [ "smooth", Color("e8dfcc") ],
	"plastic": [ "smooth", Color("d5d5d0") ],
	"roof_tiles": [ "tiles", Color("b5523b") ],
	"sandstone": [ "stone", Color("d3b683") ],
	"shingle": [ "tiles", Color("5c5a58") ],
	"slate": [ "tiles", Color("5a6068") ],
	"solar_panels": [ "glass", Color("2b3a5c") ],
	"steel": [ "metal", Color("9aa0a6") ],
	"stone": [ "stone", Color("a59c8c") ],
	"stucco": [ "smooth", Color("e3d6bd") ],
	"tar_paper": [ "smooth", Color("4a4a4a") ],
	"thatch": [ "plants", Color("9b8455") ],
	"tile": [ "tiles", Color("b5523b") ],
	"timber_framing": [ "smooth", Color("e6dcc4") ],
	"tin": [ "metal", Color("a5a9ad") ],
	"vinyl": [ "wood", Color("dcd8cc") ],
	"wood": [ "wood", Color("946b45") ],
	"zinc": [ "metal", Color("8f969b") ],
}
const MATERIAL_KEYS = {
	"building": [ "building:facade:material", "building:cladding", "building:material" ],
	"roof": [ "roof:material" ],
}

# Turn this off in the project settings to guess heights and roofs instead of using one level and a flat roof
var map_server : String = EnvFile.map_server()
var literal_buildings : bool = ProjectSettings.get_setting("openstreetmap/literal_buildings", true)
# Turn this off in the project settings to give houses without a mapped roof a flat one
var pitched_houses : bool = ProjectSettings.get_setting("openstreetmap/pitched_houses", true)
# Turn this on in the project settings to get hills, and the map server needs MAP_HILLS=1 for them
var terrain : bool = ProjectSettings.get_setting("openstreetmap/terrain", false)
# Turn this on in the project settings to get cars, cyclists and pedestrians
var traffic : bool = ProjectSettings.has_setting("openstreetmap/traffic") and ProjectSettings.get_setting_with_override("openstreetmap/traffic") and !Browser.is_on_phone()

const Airfields = preload("res://addons/openstreetmap/airfields.gd")
const AirportPlaces = preload("res://addons/openstreetmap/airport_places.gd")
const Areas = preload("res://addons/openstreetmap/areas.gd")
const Artworks = preload("res://addons/openstreetmap/artworks.gd")
const BuildingParts = preload("res://addons/openstreetmap/building_parts.gd")
const Browser = preload("res://addons/openstreetmap/scripts/browser.gd")
const EnvFile = preload("res://addons/openstreetmap/scripts/env_file.gd")
const BuildingKinds = preload("res://addons/openstreetmap/building_kinds.gd")
const Elevation = preload("res://addons/openstreetmap/elevation.gd")
const Terrain = preload("res://addons/openstreetmap/terrain.gd")
const RoadProfiles = preload("res://addons/openstreetmap/road_profiles.gd")
const RoadDecks = preload("res://addons/openstreetmap/road_decks.gd")
const Parking = preload("res://addons/openstreetmap/parking.gd")
const RoadNetwork = preload("res://addons/openstreetmap/road_network.gd")
const Railways = preload("res://addons/openstreetmap/railways.gd")
const Stations = preload("res://addons/openstreetmap/stations.gd")
const Platforms = preload("res://addons/openstreetmap/platforms.gd")
const AdvanceSigns = preload("res://addons/openstreetmap/advance_signs.gd")
const BridgeStructures = preload("res://addons/openstreetmap/bridge_structures.gd")
const VehiclePlaces = preload("res://addons/openstreetmap/vehicle_places.gd")
const Shores = preload("res://addons/openstreetmap/shores.gd")
const Garages = preload("res://addons/openstreetmap/garages.gd")
const Woods = preload("res://addons/openstreetmap/woods.gd")
const BikeRacks = preload("res://addons/openstreetmap/bike_racks.gd")
const Barriers = preload("res://addons/openstreetmap/barriers.gd")

# The maps that were read last, because tiles also need the maps of their neighbors
var recent_maps = [ ]
const MAX_RECENT_MAPS = 16
const NEIGHBORS = [ Vector2i(-1, -1), Vector2i(0, -1), Vector2i(1, -1), Vector2i(-1, 0), Vector2i(1, 0), Vector2i(-1, 1), Vector2i(0, 1), Vector2i(1, 1) ]
# All bits of a mask with one for each of the NEIGHBORS
const ALL_NEIGHBORS = 255
# Has to be longer than MAX_REACH in lane_alignment.gd, in meters
const ROAD_REACH = 200.0
var area_cache = { }

# Rough boxes of the regions that drive on the left, as west, south, east and north
const LEFT_DRIVING_REGIONS = [
	[ -11, 49.9, 1.8, 61 ], [ 14.1, 35.7, 14.6, 36.1 ], [ 32.2, 34.5, 34.6, 35.7 ],
	[ 66.5, 5, 92.5, 30 ], [ 70, 30, 77, 37 ],
	[ 97.5, -11, 102.2, 19.5 ], [ 102.2, 12.5, 104.8, 17.5 ], [ 102.2, -11, 117, 7.3 ], [ 117, -11, 141, 4.5 ], [ 113.5, 22.1, 114.5, 22.5 ],
	[ 129.4, 30, 139, 41 ], [ 139, 34, 146, 45.7 ], [ 122.9, 24, 131.4, 30 ],
	[ 112, -48, 180, -1 ],
	[ 11.5, -35, 41, -17.5 ], [ 22, -17.5, 41, -13 ], [ 30.8, -13, 41, -1 ], [ 34, -5, 42, 4.5 ], [ 29.8, -1, 35, 4 ],
	[ -78.5, 17.6, -76, 18.6 ], [ -79.5, 23.5, -72.7, 27.3 ], [ -62, 10, -60.5, 11.4 ], [ -61, 1, -54, 8.6 ],
]

# Runs before any scene loads its materials
func _init():
	Browser.skip_unused_shaders()

func _enter_tree():
	Browser.limit_picture(get_window())

func _exit_tree():
	finish_job()

# Background jobs that convert tiles
var tasks = [ ]
# Jobs share the maps that the converter remembers, and hold this while they look for one
var map_lock = Mutex.new()
var area_lock = Mutex.new()
# Nodes that a job still uses after their scene closed
var leftovers = [ ]

# Returns an id for is_running, and urgent jobs may use every core that the engine gives them
func start_job(run: Callable, is_urgent: bool = false) -> int:
	tasks.append(WorkerThreadPool.add_task(run, is_urgent))
	return tasks.back()

func is_running(task: int) -> bool:
	is_busy()
	return tasks.has(task)

# Scenes don't wait for their jobs when they close, so check this before starting the first one
func is_busy() -> bool:
	for task in tasks.duplicate():
		if WorkerThreadPool.is_task_completed(task):
			WorkerThreadPool.wait_for_task_completion(task)
			tasks.erase(task)
	if tasks.is_empty():
		for node in leftovers:
			node.free()
		leftovers.clear()
	return !tasks.is_empty()

# Call this before anything that running jobs can't handle, such as deleting its files
func finish_job():
	while is_busy():
		# Jobs that create meshes may wait for the main thread, and this answers them
		RenderingServer.force_sync()
		OS.delay_msec(1)

func pos2tile(lon, lat):
	var n = 1 << ZOOM
	var x = n * (lon / 360.0 + 0.5)
	var a = lat * PI / 180.0
	var y = n * (1 - (log(tan(a) + 1.0/cos(a)) / PI)) * 0.5
	return Vector2(x, y)

# Use this for map data because a Vector2 of tile numbers is only precise to a few meters
func pos_in_tile(lon: float, lat: float, x: int, y: int) -> Vector2:
	var n = 1 << ZOOM
	var a = lat * PI / 180.0
	var tile_x = n * (lon / 360.0 + 0.5) - x
	var tile_y = n * (1 - (log(tan(a) + 1.0/cos(a)) / PI)) * 0.5 - y
	return Vector2(tile_x*TILE_SIZE, tile_y*TILE_SIZE)

func tile2pos(x, y):
	var n = 1 << ZOOM
	var lon_deg = x * 360.0 / n - 180.0
	var lat_rad = atan(sinh(PI * (1.0 - 2.0 * y / n)))
	var lat_deg = lat_rad * 180.0 / PI
	return Vector2(lon_deg, lat_deg)

# Accepts the hex codes and CSS names used by OSM color tags, and returns UNKNOWN_COLOR for anything else
func parse_color(value: String) -> Color:
	var color_name = value.get_slice(";", 0).strip_edges().to_lower().replace("grey", "gray")
	if CSS_COLORS.has(color_name):
		return CSS_COLORS[color_name]
	var color = Color.from_string(color_name, UNKNOWN_COLOR)
	return UNKNOWN_COLOR if color.a == 0 else Color(color, 1)

# Pass "building" or "roof" as the part to get its color from the tags of a way, with its material in the alpha
func part_color(tags, part: String, kind = 0, seed = 0) -> Color:
	var color = parse_color(tags.get(part+":colour", ""))
	for key in MATERIAL_KEYS[part]:
		var material = tags.get(key, "").get_slice(";", 0).strip_edges().to_lower().replace(" ", "_")
		if !MATERIALS.has(material):
			material = material.trim_suffix("s")
		if MATERIALS.has(material):
			if color == UNKNOWN_COLOR:
				color = MATERIALS[material][1]
			return Color(color, 1.0-MATERIAL_KINDS.find(MATERIALS[material][0])/51.0)
	if part == "building" and color == UNKNOWN_COLOR:
		return BuildingKinds.default_color(kind, seed, MATERIAL_KINDS)
	return color

func drives_on_left(lon: float, lat: float) -> bool:
	for region in LEFT_DRIVING_REGIONS:
		if lon > region[0] and lat > region[1] and lon < region[2] and lat < region[3]:
			return true
	return false

# Stored maps stay compressed because browsers keep all of them in memory
static func unpack(data: PackedByteArray) -> PackedByteArray:
	if data.size() > 2 and data[0] == 0x1f and data[1] == 0x8b:
		return data.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	return data

static func read_file(file: String) -> PackedByteArray:
	return unpack(FileAccess.get_file_as_bytes(file))

static func open_map(file: String) -> XMLParser:
	var parser = XMLParser.new()
	var data = read_file(file)
	if !data.is_empty():
		parser.open_buffer(data)
	return parser

func is_valid(f):
	if !FileAccess.file_exists(f):
		return false
	var parser = open_map(f)
	while parser.read() == 0:
		var type = parser.get_node_type()
		if type == XMLParser.NODE_ELEMENT:
			var name = parser.get_node_name()
			if name == "html":
				break
			elif name == "osm":
				return true
	print("Incorrect OSM file "+f)
	DirAccess.remove_absolute(f)
	return false

# Finished tiles come from the map server, which only sends those that match this format
func finished_format() -> String:
	return "%d-%d" % [ TWM_VERSION, building_settings() ]

# Tiles that were converted with other settings look different, and this number tells them apart
func building_settings() -> int:
	return int(literal_buildings)+2*int(pitched_houses)+4*int(terrain)

func finished_file(x: int, y: int) -> String:
	return "user://tiles3d/twm/tile_%d_%d_%d.%s.gz" % [ ZOOM, x, y, finished_format() ]

func finished_url(x: int, y: int) -> String:
	return map_server.path_join("tile/%s/%d/%d/%d.twm.gz" % [ finished_format(), ZOOM, x, y ])

# The answer tells which tiles around a place are finished, and the server starts to convert the others
func finished_list_url(x: int, y: int, rings: int) -> String:
	return map_server.path_join("tiles/%s/%d/%d/%d/%d.json" % [ finished_format(), ZOOM, x, y, rings ])

static func is_finished_file(file: String) -> bool:
	return file.ends_with(".gz")

func is_finished_tile(data: PackedByteArray) -> bool:
	return data.size() > 5 and data.decode_u16(0) == TWM_ID and finished_format() == "%d-%d" % [ data[2], data[3] ]

# Older versions of the game leave finished tiles that nothing reads anymore
func remove_old_tiles():
	for name in DirAccess.get_files_at(STORAGE[0]):
		if is_finished_file(name) and !name.ends_with("."+finished_format()+".gz"):
			DirAccess.remove_absolute(STORAGE[0].path_join(name))

# True for a tile of this device that at most a new neighbor could change
func has_twm(x: int, y: int) -> bool:
	var file = FileAccess.open(twm_file(x, y), FileAccess.READ) if FileAccess.file_exists(twm_file(x, y)) else null
	return file != null and is_finished_tile(file.get_buffer(6))

# Returns the converted tile that this device has for a place, or nothing
func stored_tile(x: int, y: int) -> String:
	var file = finished_file(x, y)
	return file if FileAccess.file_exists(file) else twm_file(x, y) if has_twm(x, y) else ""

# Tiles become outdated when a neighbor arrives, because their roads line up with the roads beyond the border
func is_twm_current(twm_file: String, x: int, y: int) -> bool:
	var file = FileAccess.open(twm_file, FileAccess.READ)
	if file == null or file.get_16() != TWM_ID or file.get_8() != TWM_VERSION or file.get_8() != building_settings():
		return false
	return existing_neighbors(x, y) & ~file.get_8() == 0

# Returns a bit for each of the NEIGHBORS whose map is downloaded
func existing_neighbors(x: int, y: int) -> int:
	var mask = 0
	for i in range(NEIGHBORS.size()):
		if FileAccess.file_exists(map_file(x+NEIGHBORS[i].x, y+NEIGHBORS[i].y)):
			mask |= 1 << i
	return mask

# Reads everything the converters need from an OSM file, with nodes in units from the corner of a tile
func read_map(in_file: String, x: int, y: int) -> Dictionary:
	map_lock.lock()
	var index = recent_maps.find_custom(func(map): return map.file == in_file and map.x == x and map.y == y)
	var entry = recent_maps.pop_at(index) if index != -1 else { file = in_file, x = x, y = y, lock = Mutex.new() }
	recent_maps.push_front(entry)
	if recent_maps.size() > MAX_RECENT_MAPS:
		recent_maps.pop_back()
	map_lock.unlock()
	# Jobs that need the same map wait for the first one, and the others go on
	entry.lock.lock()
	if !entry.has("map"):
		entry.map = parse_map(in_file, x, y)
	entry.lock.unlock()
	return entry.map

func parse_map(in_file: String, x: int, y: int) -> Dictionary:
	var map = { file = in_file, x = x, y = y, nodes = { }, node_tags = { }, ways = { }, relations = [ ], highways = "", towers = "", is_sea = false, around = [ ] }
	var parser = open_map(in_file)
	var id = ""
	var tags = { }
	var refs = [ ]
	var members = [ ]
	while parser.read() == 0:
		if parser.get_node_type() != XMLParser.NODE_ELEMENT:
			continue
		match parser.get_node_name():
			"highways":
				map.highways = parser.get_named_attribute_value("data")
			"towers":
				map.towers = parser.get_named_attribute_value("data")
			"sea":
				map.is_sea = true
			"around":
				tags = { }
				map.around.append(tags)
			"node":
				id = parser.get_named_attribute_value("id")
				map.nodes[id] = pos_in_tile(float(parser.get_named_attribute_value("lon")), float(parser.get_named_attribute_value("lat")), x, y)
				tags = { }
				if !parser.is_empty():
					map.node_tags[id] = tags
			"way":
				tags = { }
				refs = [ ]
				id = parser.get_named_attribute_value("id")
				map.ways[id] = { id = id, refs = refs, tags = tags }
			"relation":
				tags = { }
				members = [ ]
				map.relations.append({ id = parser.get_named_attribute_value("id"), tags = tags, members = members })
			"nd":
				refs.append(parser.get_named_attribute_value("ref"))
			"member":
				if parser.get_named_attribute_value("type") == "way":
					members.append({ id = parser.get_named_attribute_value("ref"), role = parser.get_named_attribute_value("role") })
			"tag":
				tags[parser.get_named_attribute_value("k")] = parser.get_named_attribute_value("v")
	map.relations = map.relations.filter(func(relation): return relation.tags.get("type", "") == "multipolygon")
	Stations.prepare(map)
	return map

func twm_file(x: int, y: int) -> String:
	return "user://tiles3d/twm/tile_"+str(ZOOM)+"_"+str(x)+"_"+str(y)+".twm"

# Stored maps older than this get downloaded again while their tiles are open, and 0 keeps them forever
var max_map_age_hours = 24.0

func is_outdated(file: String) -> bool:
	return max_map_age_hours > 0 and FileAccess.file_exists(file) and Time.get_unix_time_from_system()-FileAccess.get_modified_time(file) > 3600*max_map_age_hours

# Swaps a stored map for its newer copy, and tiles that show it have to be converted again when it changed
func replace_map(renewed: Dictionary):
	http.put(renewed)
	if !renewed.is_changed or is_finished_file(renewed.file):
		return
	forget_maps([ renewed.file ])
	if renewed.file.get_file().begins_with("area_"):
		# Any tile along a river may show its outline
		for name in DirAccess.get_files_at(STORAGE[0]):
			if !is_finished_file(name):
				DirAccess.remove_absolute(STORAGE[0].path_join(name))
		return
	var place = renewed.file.get_basename().get_file().split("_")
	for tile in [ Vector2i.ZERO ]+NEIGHBORS:
		DirAccess.remove_absolute(twm_file(int(place[2])+tile.x, int(place[3])+tile.y))

# Call this after files changed on disk, and only while no job runs. Files that came or went without a change keep the heights
func forget_maps(files: Array, is_changed: bool = true):
	recent_maps = recent_maps.filter(func(map): return !files.has(map.file))
	if is_changed:
		Elevation.forget_corners()
	for file in files:
		area_cache.erase(file.get_file().trim_prefix("area_").get_basename())

func map_file(x: int, y: int) -> String:
	return "user://tiles3d/osm/tile_"+str(ZOOM)+"_"+str(x)+"_"+str(y)+".osm"

const GROUND_PREFIX = "ground_"
const STORAGE = [ "user://tiles3d/twm", "user://tiles3d/osm", "user://tiles3d/dem", "user://tiles3d/map" ]

func stored_files() -> Array:
	var files = [ ]
	for folder in STORAGE:
		if DirAccess.dir_exists_absolute(folder):
			files.append_array(Array(DirAccess.get_files_at(folder)).map(func(name): return folder.path_join(name)))
	return files

# Returns how many bytes the downloaded maps and converted tiles take up
func storage_size() -> int:
	var size = 0
	for name in stored_files():
		var file = FileAccess.open(name, FileAccess.READ)
		size += file.get_length() if file != null else 0
	return size

# Only call this while no map is open, and everything is downloaded again when it's needed
func clear_storage():
	finish_job()
	http.finish_saving()
	http.renewed.clear()
	for name in stored_files():
		DirAccess.remove_absolute(name)
	recent_maps.clear()
	Elevation.forget_corners()
	Terrain.forget()
	area_cache.clear()
	http.failed.clear()
	if OS.has_feature("web"):
		JavaScriptBridge.force_fs_sync()

# The .env file names a map server, and the server folder of this repository has one to run yourself
func map_url(x: int, y: int) -> String:
	return map_server.path_join("%d/%d/%d.osm.gz" % [ ZOOM, x, y ])

func area_url(id: String) -> String:
	return map_server.path_join("area/%s.osm.gz" % id)

func picture_url(place: Vector2i) -> String:
	return map_server.path_join("elevation/"+Terrain.picture_name(place.x, place.y).replace("_", "/"))

# Shows the ground from above in the area of an elevation picture
func ground_url(place: Vector2i) -> String:
	return map_server.path_join("ground/"+Terrain.picture_name(place.x, place.y).replace("_", "/"))

func ground_file(place: Vector2i) -> String:
	return "user://tiles3d/dem/"+GROUND_PREFIX+Terrain.picture_name(place.x, place.y)

func area_file(id: String) -> String:
	return "user://tiles3d/osm/area_"+id+".osm"

# Lists what else has to be downloaded before a tile can be converted
func missing_downloads(in_file: String, x: int, y: int) -> Array:
	var map = read_map(in_file, x, y)
	var downloads = [ ]
	for id in Areas.incomplete_relations(map.relations, map.ways):
		downloads.append({ url = area_url(id), file = area_file(id) })
	downloads = downloads.filter(func(download): return !is_valid(download.file))
	return downloads+(Terrain.missing_pictures(x, y).map(func(place): return { url = picture_url(place), file = Terrain.picture_file(place.x, place.y) }) if terrain and map_server != "" else [ ])

# Collects the ways and nodes of a tile and of its neighbors, and the cells of elevation.gd that every way is in
func add_bridge_maps(map: Dictionary) -> Dictionary:
	var result = { ways = map.ways.duplicate(), nodes = map.nodes.duplicate(), cells = { } }
	for id in map.ways:
		result.cells[id] = 1
	var mask = existing_neighbors(map.x, map.y)
	for i in range(NEIGHBORS.size()):
		if mask & (1 << i) == 0:
			continue
		var tile = NEIGHBORS[i]
		var neighbor = read_map(map_file(map.x+tile.x, map.y+tile.y), map.x+tile.x, map.y+tile.y)
		var offset = TILE_SIZE*Vector2(tile)
		for id in neighbor.nodes:
			if !result.nodes.has(id):
				result.nodes[id] = neighbor.nodes[id]+offset
		for id in neighbor.ways:
			result.cells[id] = result.cells.get(id, 0) | (2 << i)
			if !result.ways.has(id):
				# Only helps to get junctions right, and the neighbor draws it
				result.ways[id] = { id = id, refs = neighbor.ways[id].refs, tags = neighbor.ways[id].tags, is_foreign = true }
	# Copies keep the maps as they are, because other threads read them too
	for id in result.ways:
		result.ways[id] = result.ways[id].merged({ cells = result.cells[id] })
	return result

# Returns the maps of the neighbors that are already there
func neighbor_maps(map: Dictionary) -> Array:
	var mask = existing_neighbors(map.x, map.y)
	return range(NEIGHBORS.size()).filter(func(i): return mask & (1 << i) != 0).map(func(i): return read_map(map_file(map.x+NEIGHBORS[i].x, map.y+NEIGHBORS[i].y), map.x+NEIGHBORS[i].x, map.y+NEIGHBORS[i].y))

# Tiles have the same size everywhere, and that makes a meter grow with latitude
func units_per_meter(y: int) -> float:
	return scale_at(y+0.5)

# Rows are tiles from the north, and the scale changes a little across each of them
func scale_at(row: float) -> float:
	return 1.0/cos(deg_to_rad(tile2pos(0, row).y))

# Returns the outer and inner rings of a downloaded relation in units from the corner of a tile
func area_rings(id: String, x: int, y: int) -> Dictionary:
	area_lock.lock()
	if !area_cache.has(id):
		# Rivers span many tiles, and geographic coordinates serve all of them
		var parser = open_map(area_file(id))
		var nodes = { }
		var ways = { }
		var refs = [ ]
		var members = { inner = [ ], outer = [ ] }
		while parser.read() == 0:
			if parser.get_node_type() != XMLParser.NODE_ELEMENT:
				continue
			match parser.get_node_name():
				"node":
					nodes[parser.get_named_attribute_value("id")] = [ float(parser.get_named_attribute_value("lon")), float(parser.get_named_attribute_value("lat")) ]
				"way":
					refs = [ ]
					ways[parser.get_named_attribute_value("id")] = refs
				"nd":
					refs.append(parser.get_named_attribute_value("ref"))
				"member":
					if ways.has(parser.get_named_attribute_value("ref")):
						members["inner" if parser.get_named_attribute_value("role") == "inner" else "outer"].append(ways[parser.get_named_attribute_value("ref")])
		area_cache[id] = { }
		for role in members:
			area_cache[id][role] = BuildingParts.assemble_rings(members[role]).map(func(ring): return ring.slice(1).map(func(ref): return nodes[ref]))
	var area = area_cache[id]
	area_lock.unlock()
	var rings = { }
	for role in area:
		rings[role] = area[role].map(func(ring): return PackedVector2Array(ring.map(func(p): return pos_in_tile(p[0], p[1], x, y))))
	return rings

# Returns false when a download is missing and the tile should be converted again another time
func gen_twm(in_file, out_file, x, y) -> bool:
	var map = read_map(in_file, x, y)
	var nodes = map.nodes
	var rect = Rect2(Vector2(0, 0), Vector2(osm.TILE_SIZE, osm.TILE_SIZE))
	var trees = [ ]
	var rocks = [ ]
	var post_boxes = [ ]
	var fountains = [ ]
	for id in map.node_tags:
		var tags = map.node_tags[id]
		var pos = nodes[id]
		if !rect.has_point(pos):
			continue
		if tags.get("natural", "") == "tree":
			add_item(trees, pos, 0.05)
		if tags.get("crossing", "") == "traffic_signals":
			add_item(rocks, pos, 0.05)
		if tags.get("amenity", "") == "post_box":
			add_item(post_boxes, pos, 0.5)
		elif tags.get("amenity", "") == "fountain":
			add_item(fountains, pos, 0.5)
	var position = tile2pos(x+0.5, y+0.5)
	var scale = units_per_meter(y)
	var neighbors = existing_neighbors(x, y)
	var bridge_map = add_bridge_maps(map)
	var is_complete = true
	var rings = { }
	for id in Areas.incomplete_relations(map.relations, map.ways):
		if is_valid(area_file(id)):
			rings[id] = area_rings(id, x, y)
		else:
			is_complete = false
	# Tiles only get their real name once they're complete, because the app may stop at any time
	var new_file = out_file+".new"
	var out = FileAccess.open(new_file, FileAccess.WRITE)
	out.store_16(TWM_ID)
	out.store_8(TWM_VERSION)
	out.store_8(building_settings())
	out.store_8(neighbors)
	var hills = null
	if terrain:
		hills = Terrain.new(Vector2i(x, y), TILE_SIZE, scale_at)
		var maps = { Vector2i.ZERO: map }
		for neighbor in neighbor_maps(map):
			maps[Vector2i(neighbor.x-x, neighbor.y-y)] = neighbor
		hills.set_maps(maps, scale)
		hills.set_roads(RoadProfiles.build(bridge_map.ways, bridge_map.nodes, bridge_map.cells, TILE_SIZE, scale, Vector2i(x, y), hills), bridge_map.ways, bridge_map.nodes, bridge_map.cells, scale)
	var areas = Areas.build(map.ways, map.relations, nodes, rect, rings, scale, map.is_sea, map.around)
	# Lanes line up with the roads this far beyond the border
	var near = rect.grow(ROAD_REACH*scale)
	var roads = bridge_map.ways.values().filter(func(way): return way.tags.has("highway") and near.intersects(Elevation._box(way, bridge_map.nodes), true))
	var railways = bridge_map.ways.values().filter(func(way): return way.tags.get("railway", "") in Railways.DRAWN)
	var tunnels = Elevation.short_tunnels(bridge_map.ways, bridge_map.nodes, scale, hills)
	var elevations = Elevation.build_tile(bridge_map.ways, bridge_map.nodes, bridge_map.cells, TILE_SIZE, scale, tunnels, Vector2i(x, y), hills)
	if hills != null:
		RoadProfiles.add_supports(elevations, bridge_map.ways, bridge_map.nodes, hills.profiles, TILE_SIZE, scale, hills)
	var upper_aisles = Garages.raise_driveways(elevations, bridge_map.ways, bridge_map.nodes, scale, hills)
	roads = roads.filter(func(way): return !upper_aisles.has(way.id))
	var buildings = BuildingParts.build(map.ways, map.relations, nodes, rect, scale, literal_buildings, pitched_houses, part_color, hills, RoadDecks.new(bridge_map.ways, bridge_map.nodes, elevations, scale), map.node_tags)
	var towers = BridgeStructures.parse_towers(map.towers, func(lon, lat): return pos_in_tile(lon, lat, x, y))
	var bridges = BridgeStructures.plan(bridge_map.ways, bridge_map.nodes, elevations, scale, drives_on_left(position.x, position.y), towers, hills)
	var highways = AdvanceSigns.parse(map.highways, func(lon, lat): return pos_in_tile(lon, lat, x, y))
	highways.uses_miles = highways.uses_miles or AdvanceSigns.MILES_AREA.has_point(position)
	var network = RoadNetwork.build(roads, bridge_map.nodes, map.node_tags, rect, scale, drives_on_left(position.x, position.y), elevations, Areas.creek_strips(bridge_map.ways, bridge_map.nodes, rect, scale), tunnels, buildings, bridges, highways, railways, hills, bridge_map.ways)
	var stops = Railways.find_stops(map, scale)
	network.stops = stops.filter(func(stop): return rect.has_point(stop.position))
	network.platforms = Platforms.find(network, map, nodes, stops, rect, scale, buildings, hills)
	Platforms.open_walls(network.decks, network.platforms.slabs, scale, hills)
	trees = Railways.find_clear(network.tracks, trees, scale)
	for list in [ trees, rocks, post_boxes, fountains ]:
		for i in range(list.size()-1, -1, -1):
			if network.tunnel_areas.any(func(area): return Geometry2D.is_point_in_polygon(list[i], area)):
				list.remove_at(i)
	network.racks = BikeRacks.find_racks(network, nodes, map.node_tags, map.ways, rect, scale, buildings).filter(func(rack): return !network.tunnel_areas.any(func(area): return Geometry2D.is_point_in_polygon(rack.position, area)))
	network.barriers = Barriers.find(network, map.ways, nodes, map.node_tags, rect, scale, buildings)
	network.erase("tunnel_areas")
	var parking = Parking.build(map.ways, map.relations, nodes, map.node_tags, rect, scale)
	network.signs.append_array(parking.parking_signs)
	parking.erase("parking_signs")
	var cars = parking.cars
	parking.erase("cars")
	network.merge(parking)
	var airfields = Airfields.build(map.ways, map.relations, nodes, map.node_tags, rect, scale, buildings, hills)
	network.lots.append_array(airfields.lots)
	network.field_lines = airfields.field_lines
	network.pads = airfields.pads
	network.vehicles = airfields.vehicles+cars+VehiclePlaces.build(network, rect, scale)
	network.vehicles.append_array(AirportPlaces.build(map, neighbor_maps(map), TILE_SIZE, units_per_meter))
	for building in buildings:
		if building.get("is_open", false) and !building.is_level and building.bottom < scale:
			network.lots.append({ pieces = building.pieces, surface = "asphalt" })
		# Halls and canopies of stations have a floor instead of grass
		elif building.get("is_hall", false) and building.bottom <= 0.1 or building.bottom > scale and network.platforms.slabs.any(func(slab): return slab.lifts[0] < 2.0*scale and !Geometry2D.intersect_polygons(slab.points, building.points).is_empty()):
			network.lots.append({ pieces = building.pieces, surface = "concrete" })
	for garage in network.garages:
		for line in garage.lines if garage.has_ground else [ ]:
			network.space_lines.append_array(line)
	BuildingParts.furnish(buildings, network, scale, literal_buildings, part_color, hills)
	Shores.add_to(network, areas.water, buildings, rect, scale)
	areas.woods = Woods.plant(areas.woods, network, buildings, areas.water, rect, scale, Vector2i(x, y))
	# Center lines are yellow in the Americas and white almost everywhere else
	network.yellow_center = position.x < -30
	out.store_var(buildings)
	out.store_var(areas)
	out.store_var(network)
	store_list(out, trees)
	store_list(out, rocks)
	store_list(out, post_boxes)
	store_list(out, fountains)
	var artworks = Artworks.find(map, rect, scale, buildings, part_color)
	for artwork in artworks if hills != null else [ ]:
		var owner = null
		for building in buildings if artwork.on_wall or artwork.bottom > 0 else [ ]:
			if Geometry2D.is_point_in_polygon(artwork.position-0.3*scale*artwork.direction*int(artwork.on_wall), building.points):
				owner = building
		artwork.base = owner.base if owner != null else hills.ground_at(artwork.position)
	out.store_var(artworks)
	out.store_var(Areas.incomplete_relations(map.relations, map.ways))
	out.store_var(hills.grid if hills != null else PackedFloat32Array())
	out.close()
	DirAccess.rename_absolute(new_file, out_file)
	return is_complete

func add_item(list, item, min_dist):
	for i in list:
		if (i - item).length() < min_dist:
			return
	list.append(item)

func store_list(out, l):
	out.store_16(l.size())
	for t in l:
		out.store_float(t.x)
		out.store_float(t.y)
