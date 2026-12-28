extends HTTPRequest

var queue = []
var downloading = false
# Optional downloads that failed in this session and won't be tried again
var failed = { }
# The server limits how much one address may download, and this many tries get past that
const MAX_TRIES = 5
const HEADERS = [ "User-Agent: godot-openstreetmap" ]
const FIRST_WAIT = 4.0
const MAX_WAIT = 60.0
var resume_time = 0
# The region that the map server gets ready for these downloads, with the end_time that it expects, or the problem that it has
var preparation = { }
# Interfaces show this while downloads wait after a failure, and it's empty otherwise
var trouble = ""
# Quiet downloads fetch maps before anyone needs them, and stop for a while after one fails
const QUIET_PAUSE = 600.0
var quiet_time = 0
# Newer copies of stored maps that wait next to the old ones until no tile gets converted
var renewed = [ ]
# Tells which files that arrived in this session contain bridges
var bridge_files = { }
# Maps get checked outside the main thread
var save_task = -1
var saved_request = null
var save_result = { }

# Small questions to the map server don't wait for the downloads
var asker = HTTPRequest.new()
var answer_method = Callable()
const ANSWER_TIMEOUT = 4.0
# Servers that don't convert tiles only get asked once
var can_ask = true

signal downloaded(file)
var wait_timer = Timer.new()

func _ready():
	# Maps also arrive while the game is paused
	process_mode = PROCESS_MODE_ALWAYS
	wait_timer.one_shot = true
	wait_timer.timeout.connect(process_queue)
	add_child(wait_timer)
	asker.timeout = ANSWER_TIMEOUT
	asker.request_completed.connect(_on_answer)
	add_child(asker)
	request_completed.connect(_on_HTTPRequest_completed)

# Interfaces can tell people that the download continues later
func is_waiting() -> bool:
	return !queue.is_empty() and Time.get_ticks_msec() < get_resume_time()

# Requests for a region that isn't ready wait on their own, and the others go on
func get_resume_time() -> int:
	return max(resume_time, queue.map(func(request): return request.resume_time).min())

func is_preparing() -> bool:
	return preparation.has("end_time")

# Pass what the map server answers about a region, or null when it's ready
func set_preparation(details):
	preparation = { }
	if details is Dictionary and details.has("seconds"):
		preparation = { region = str(details.get("region", "this region")), end_time = Time.get_ticks_msec()+int(1000*float(details.seconds)) }
	elif details is Dictionary and details.has("problem"):
		preparation = { problem = str(details.problem) }

# Interfaces show this while the center of the map is missing
func get_preparation_text() -> String:
	if preparation.has("problem"):
		return preparation.problem
	if !is_preparing():
		return ""
	var seconds = 0.001*(preparation.end_time-Time.get_ticks_msec())
	var time = "almost ready"
	if seconds > 90:
		time = "about %d minutes left" % ceili(seconds/60)
	elif seconds > 5:
		time = "about %d seconds left" % (5*ceili(seconds/5))
	return "Preparing the map of %s, %s" % [ preparation.region, time ]

# True when nothing arrives soon that anyone waits for
func is_idle() -> bool:
	return is_waiting() or queue.all(func(request): return request.is_quiet)

func is_downloading_quietly() -> bool:
	return !queue.is_empty() or save_task != -1

func can_download_quietly() -> bool:
	return queue.is_empty() and save_task == -1 and Time.get_ticks_msec() >= quiet_time

func _process(_delta):
	if save_task != -1 and WorkerThreadPool.is_task_completed(save_task):
		finish_saving()

# Call this before deleting files
func finish_saving():
	if save_task == -1:
		return
	WorkerThreadPool.wait_for_task_completion(save_task)
	save_task = -1
	finish_save()

func _exit_tree():
	if save_task != -1:
		WorkerThreadPool.wait_for_task_completion(save_task)

func process_queue():
	if is_waiting():
		wait_timer.start(0.001*(get_resume_time()-Time.get_ticks_msec())+0.05)
	elif !downloading and save_task == -1:
		while !queue.is_empty() and !is_waiting():
			var next = queue.find_custom(func(request): return request.resume_time <= Time.get_ticks_msec())
			queue.push_front(queue.pop_at(next))
			var request = queue.front()
			set_download_file("user://http_download")
			# Browsers set their own name
			if request(request.url, [ ] if OS.has_feature("web") else HEADERS) == OK:
				downloading = true
				print("Downloading "+request.file+" from "+request.url)
				break
			else:
				print("Cannot download "+request.url)
				queue.pop_front()

# The method also gets called when an optional download fails
func download(url: String, file, object, method, args, is_optional = false):
	add_request(url, file, [ { object=object, method = method, args = args } ], is_optional, false)

# Maps that are already stored get compared, and the map node replaces them when they changed
func download_quietly(url: String, file: String):
	add_request(url, file, [ ], true, true)

func add_request(url: String, file: String, actions: Array, is_optional: bool, is_quiet: bool):
	var found = false
	for e in queue:
		if e.file == file:
			e.actions.append_array(actions)
			e.is_optional = e.is_optional and is_optional
			e.is_quiet = e.is_quiet and is_quiet
			found = true
	if !found:
		queue.append({ url = url, file = file, is_optional = is_optional, is_quiet = is_quiet, tries = 0, resume_time = 0, actions = actions })
	process_queue()

# Calls the method with the JSON of the answer or null, and a newer question replaces an older one
func ask(url: String, method: Callable) -> bool:
	asker.cancel_request()
	answer_method = method
	return can_ask and asker.request(url, [ ] if OS.has_feature("web") else HEADERS) == OK

func _on_answer(result, response_code, _headers, body):
	can_ask = response_code != 404
	if answer_method.is_valid():
		answer_method.call(JSON.parse_string(body.get_string_from_utf8()) if result == RESULT_SUCCESS and response_code == 200 else null)

func cancel_question():
	asker.cancel_request()
	answer_method = Callable()

func cancel():
	queue.clear()
	if downloading:
		downloading = false
		cancel_request()

# Returns the seconds that the server asks for, or longer waits after every try
func get_wait(headers: PackedStringArray, tries: int) -> float:
	for header in headers:
		if header.to_lower().begins_with("retry-after:"):
			var seconds = header.get_slice(":", 1).strip_edges()
			if seconds.is_valid_int():
				return clamp(float(seconds), 1.0, MAX_WAIT)
	return min(FIRST_WAIT*pow(2, tries-1), MAX_WAIT)

func _on_HTTPRequest_completed(result, response_code, headers, body):
	downloading = false
	if queue.is_empty():
		return
	var request = queue.front()
	var details = get_details(headers, body) if result == RESULT_SUCCESS and response_code == 503 else null
	if !request.is_quiet:
		set_preparation(details)
	trouble = "" if details != null else get_trouble(result, response_code)
	if details != null:
		wait_for_region(request, details, get_wait(headers, 1))
	elif result == RESULT_SUCCESS and response_code == 200:
		saved_request = request
		save_result = { is_valid = false }
		if OS.has_feature("nothreads"):
			save(request.file, save_result)
			finish_save()
		else:
			save_task = WorkerThreadPool.add_task(save.bind(request.file, save_result))
	else:
		finish_request(request, false, headers, MISSING if response_code == 404 else "result "+str(result)+", HTTP status "+str(response_code))

static func get_trouble(result: int, response_code: int) -> String:
	if result == RESULT_SUCCESS and response_code in [ 200, 404 ]:
		return ""
	if result == RESULT_SUCCESS and response_code in [ 429, 503 ]:
		return "The map server is busy, trying again soon"
	return "The map server doesn't answer, trying again soon"

# Returns what the map server tells about a region that isn't ready, or null
func get_details(headers: PackedStringArray, body: PackedByteArray):
	# Browsers leave out the space between name and value
	var is_json = Array(headers).any(func(header): return header.to_lower().replace(" ", "").begins_with("content-type:application/json"))
	var details = JSON.parse_string(get_answer_text(body)) if is_json else null
	return details if details is Dictionary else null

# Downloads go to a file, and so do the answers about them
func get_answer_text(body: PackedByteArray) -> String:
	return (body if !body.is_empty() else FileAccess.get_file_as_bytes("user://http_download")).get_string_from_utf8()

# These tries don't count, because the region gets ready while the game asks
func wait_for_region(request, details: Dictionary, wait: float):
	if request.is_quiet:
		quiet_time = Time.get_ticks_msec()+int(1000*max(wait, float(details.get("seconds", QUIET_PAUSE))))
		queue.erase(request)
	else:
		request.resume_time = Time.get_ticks_msec()+int(1000*wait)
	process_queue()

# Files that a tile may be reading right now only get replaced by the map node
func finish_save():
	var request = saved_request
	saved_request = null
	if save_result.is_valid:
		if !osm.is_finished_file(request.file):
			bridge_files[request.file] = save_result.has_bridges
		if FileAccess.file_exists(request.file):
			renewed.append(save_result)
		else:
			put(save_result)
	# Canceled requests keep their file and nobody waits for them
	if !queue.is_empty() and is_same(queue.front(), request):
		finish_request(request, save_result.is_valid, PackedStringArray(), NOT_A_MAP)
	else:
		process_queue()

func finish_request(request, is_downloaded: bool, headers: PackedStringArray, problem: String):
	request.tries += 1
	if !is_downloaded and request.is_quiet:
		# A single broken map doesn't say anything about the others
		if !(problem in [ NOT_A_MAP, MISSING ]):
			quiet_time = Time.get_ticks_msec()+int(1000*QUIET_PAUSE)
		queue.pop_front()
		process_queue()
		return
	# The device converts a tile itself when the finished one doesn't arrive, and draws it without the areas that the server doesn't have
	if !is_downloaded and !(request.is_optional and problem == MISSING) and !osm.is_finished_file(request.file) and (request.tries < MAX_TRIES or !request.is_optional):
		# Maps that are needed stay in the queue, and the others get their turn first
		var wait = get_wait(headers, request.tries)
		print("Trying "+request.file+" again in "+str(wait)+" s ("+problem+")")
		if request.tries >= MAX_TRIES:
			queue.push_back(queue.pop_front())
		resume_time = Time.get_ticks_msec()+int(1000*wait)
		process_queue()
		return
	if is_downloaded:
		print("Downloaded "+request.file)
	else:
		failed[request.file] = true
		print("HTTP request for "+request.file+" failed ("+problem+")")
	queue.pop_front()
	for a in request.actions:
		a.object.callv(a.method, a.args)
	if is_downloaded:
		downloaded.emit(request.file)
	process_queue()

const NEW = ".new"
const NOT_A_MAP = "not a map"
const MISSING = "not on the server"

# Moves a checked map to its place, and browsers get it from memory because their storage fails when a file disappears while it saves
func put(answer: Dictionary):
	if answer.has("data"):
		write(answer.file, answer.data)
	else:
		DirAccess.rename_absolute(answer.file+NEW, answer.file)
	if is_picture_file(answer.file):
		osm.Terrain.forget()

# Elevation pictures stay as they are, and all other files get compressed
static func is_picture_file(file: String) -> bool:
	return file.ends_with(".png")

static func is_picture(data: PackedByteArray) -> bool:
	return data.slice(0, 8).hex_encode() == "89504e470d0a1a0a"

static func write(file: String, data: PackedByteArray) -> bool:
	var output = FileAccess.open(file, FileAccess.WRITE)
	return output != null and output.store_buffer(data)

static func is_map(data: PackedByteArray) -> bool:
	var start = data.slice(0, 300).get_string_from_utf8()
	var end = data.slice(max(0, data.size()-600)).get_string_from_utf8()
	return start.contains("<osm") and end.contains("</osm>")

# Checks a complete download and stores it next to its file, and pages or incomplete answers that aren't map data stay invalid
func save(file: String, answer: Dictionary):
	var packed = FileAccess.get_file_as_bytes("user://http_download")
	var data = osm.unpack(packed)
	var is_finished = osm.is_finished_file(file)
	if !(osm.is_finished_tile(data) if is_finished else is_picture(data) if is_picture_file(file) else is_map(data)):
		return
	if packed.size() == data.size() and !is_picture_file(file):
		# Browsers unpack some answers on their own
		packed = data.compress(FileAccess.COMPRESSION_GZIP)
	var old_data = osm.read_file(file) if FileAccess.file_exists(file) else PackedByteArray()
	answer.file = file
	if OS.has_feature("web"):
		answer.data = packed
	elif !write(file+NEW, packed):
		return
	answer.is_changed = data != old_data
	answer.has_bridges = !is_finished and !is_picture_file(file) and [ data, old_data ].any(func(bytes): return osm.mentions_bridges(bytes))
	answer.is_valid = true
