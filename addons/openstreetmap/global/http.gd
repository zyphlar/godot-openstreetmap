extends HTTPRequest

var queue = []
var downloading = false
# Optional downloads that failed in this session and won't be tried again
var failed = { }

func _ready():
	request_completed.connect(_on_HTTPRequest_completed)

func process_queue():
	if !downloading:
		while !queue.is_empty():
			var request = queue.front()
			set_download_file("user://http_download")
			if request(request.url) == RESULT_SUCCESS:
				downloading = true
				print("Downloading "+request.file+" from "+request.url)
				break
			else:
				print("Cannot download "+request.url)
				queue.pop_front()

# The method also gets called when an optional download fails
func download(url, file, object, method, args, is_optional = false):
	var found = false
	for e in queue:
		if e.url == url && e.file == file:
			e.actions.append( { object=object, method = method, args = args } )
			found = true
	if !found:
		queue.append({url=url, file=file, object=object, is_optional = is_optional, actions = [ { object=object, method = method, args = args } ] })
	process_queue()

func cancel():
	queue.clear()
	if downloading:
		downloading = false
		cancel_request()

func _on_HTTPRequest_completed(result, response_code, headers, body):
	downloading = false
	var request = queue.front()
	if result == RESULT_SUCCESS and response_code == 200:
		DirAccess.rename_absolute("user://http_download", request.file)
		print("Downloaded "+request.url)
	else:
		failed[request.url] = true
		print("HTTP request for "+request.url+" failed (result "+str(result)+", HTTP status "+str(response_code)+")")
	queue.pop_front()
	if (result == RESULT_SUCCESS and response_code == 200) or request.is_optional:
		for a in request.actions:
			a.object.callv(a.method, a.args)
	process_queue()
