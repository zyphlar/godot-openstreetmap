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
var wait_timer = Timer.new()

func _ready():
	wait_timer.one_shot = true
	wait_timer.timeout.connect(process_queue)
	add_child(wait_timer)
	request_completed.connect(_on_HTTPRequest_completed)

# Interfaces can tell people that the download continues later
func is_waiting() -> bool:
	return !queue.is_empty() and Time.get_ticks_msec() < resume_time

# True when nothing arrives soon
func is_idle() -> bool:
	return queue.is_empty() or is_waiting()

func process_queue():
	if is_waiting():
		wait_timer.start(0.001*(resume_time-Time.get_ticks_msec())+0.05)
	elif !downloading:
		while !queue.is_empty():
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
	var found = false
	for e in queue:
		if e.file == file:
			e.actions.append( { object=object, method = method, args = args } )
			found = true
	if !found:
		queue.append({url=url, file=file, object=object, is_optional = is_optional, tries = 0, actions = [ { object=object, method = method, args = args } ] })
	process_queue()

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
	var is_downloaded = result == RESULT_SUCCESS and response_code == 200 and save(request.file)
	request.tries += 1
	if !is_downloaded and (request.tries < MAX_TRIES or !request.is_optional):
		# Maps that are needed stay in the queue, and the others get their turn first
		var wait = get_wait(headers, request.tries)
		print("Trying "+request.file+" again in "+str(wait)+" s (result "+str(result)+", HTTP status "+str(response_code)+")")
		if request.tries >= MAX_TRIES:
			queue.push_back(queue.pop_front())
		resume_time = Time.get_ticks_msec()+int(1000*wait)
		process_queue()
		return
	if is_downloaded:
		print("Downloaded "+request.file)
	else:
		failed[request.file] = true
		print("HTTP request for "+request.file+" failed (result "+str(result)+", HTTP status "+str(response_code)+")")
	queue.pop_front()
	for a in request.actions:
		a.object.callv(a.method, a.args)
	process_queue()

# Unpacks a finished download, and returns false for pages and incomplete answers that aren't map data
func save(file: String) -> bool:
	var data = FileAccess.get_file_as_bytes("user://http_download")
	if data.size() > 2 and data[0] == 0x1f and data[1] == 0x8b:
		data = data.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	var start = data.slice(0, 300).get_string_from_utf8()
	var end = data.slice(max(0, data.size()-600)).get_string_from_utf8()
	if !start.contains("<osm") or !end.contains("</osm>"):
		return false
	var output = FileAccess.open(file, FileAccess.WRITE)
	if output == null:
		return false
	output.store_buffer(data)
	return true
