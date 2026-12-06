class_name CardArtCache
extends RefCounted
## The game reads all of its data from the BHworks server, which mirrors the GitHub repository every few minutes
## (homeserver/mirror_sync.mjs). Offline, the bundled catalog and cached art are used.
const MIRROR := "https://chao.xiangwu.cc/repo/"
static var remote_roots: Array = [MIRROR]
## Card art is not bundled since 0.19.0, so a library page can ask for hundreds of files at once.
const MAX_DOWNLOADS := 6
static var _active_downloads := 0
## A source that refuses connections (cannot connect, resolve or shake hands) is skipped for a short while instead of
## costing every file the same failure. A slow source is not skipped: on a slow line every download is slow, and
## skipping it left a whole library or battle without pictures.
static var _skip_until: Dictionary = {}
static var unreachable_ms := 30000
## A download is abandoned when no new byte arrives for this long, not after a fixed total time: at 8 KB/s a 300 KB
## picture takes most of a minute and is still worth waiting for. MAX_DOWNLOAD_MS caps one file all the same.
static var stall_ms := 20000
const MAX_DOWNLOAD_MS := 300000

## The card catalog comes from the server as well (it copies GitHub, which stays the source of truth).
static func catalog_roots() -> Array:
	return [MIRROR]
static var running: Dictionary = {}
static var directory := "user://card-art"
static var textures: Dictionary = {}
static var failures: Dictionary = {}

static func valid_id(id: String) -> bool:
	if id.length() != 64: return false
	for c in id:
		if not c in "0123456789abcdef": return false
	return true

static func valid_token_art_ids(value: Variant, definition: Dictionary) -> bool:
	if not value is Dictionary or value.size() > 12: return false
	var names := {}
	for token in definition.get("tokens", []): names[token.token_id] = true
	for key in value:
		if not names.has(key) or not value[key] is String or not valid_id(value[key]): return false
	return true

static func record_token_art_ids(record: Dictionary) -> Dictionary:
	var result := {}
	var art: Variant = record.get("token_art", {})
	if not art is Dictionary: return result
	for token in record.get("definition", {}).get("tokens", []):
		var entry: Variant = art.get(token.token_id, {})
		if entry is Dictionary and entry.get("id") is String and valid_id(entry.id): result[token.token_id] = entry.id
	return result

## Downloads a content-addressed asset, trying each source in order; callers verify its SHA-256.
static func download(path: String, limit: int, tree: SceneTree) -> PackedByteArray:
	while _active_downloads >= MAX_DOWNLOADS: await tree.process_frame
	_active_downloads += 1
	var result := await _download(path, limit, tree)
	_active_downloads -= 1
	return result

static func _download(path: String, limit: int, tree: SceneTree) -> PackedByteArray:
	for root in remote_roots:
		if int(_skip_until.get(root, 0)) > Time.get_ticks_msec(): continue
		var http := HTTPRequest.new()
		http.timeout = MAX_DOWNLOAD_MS / 1000.0
		http.max_redirects = 0
		http.body_size_limit = limit
		tree.root.add_child(http)
		var bytes := PackedByteArray()
		if http.request(str(root)+path) == OK:
			var tracked := DownloadTracker.track(http, "卡牌音效" if path.begins_with("data/sounds/") else ("卡牌特效" if path.begins_with("data/effects/") else "卡图"))
			var response: Array = await _await_progress(http, tree)
			DownloadTracker.finish(tracked)
			if response[0] == HTTPRequest.RESULT_SUCCESS and response[1] == 200: bytes = response[3]
			elif response[0] in [HTTPRequest.RESULT_CANT_CONNECT, HTTPRequest.RESULT_CANT_RESOLVE, HTTPRequest.RESULT_CONNECTION_ERROR, HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR]: _skip_until[root] = Time.get_ticks_msec() + unreachable_ms
		http.queue_free()
		if not bytes.is_empty(): return bytes
	return PackedByteArray()

## Waits for the request like request_completed would, but cancels it once stall_ms pass without a new byte. A request
## that never got past resolving or connecting reports RESULT_CANT_CONNECT (the source counts as unreachable); one that
## stalled after connecting reports RESULT_TIMEOUT (a slow line, the source stays in use).
static func _await_progress(http: HTTPRequest, tree: SceneTree) -> Array:
	var outcome: Array = []
	http.request_completed.connect(func(result, code, headers, body): outcome.assign([result, code, headers, body]), CONNECT_ONE_SHOT)
	var seen := -1
	var moved_at := Time.get_ticks_msec()
	while outcome.is_empty():
		await tree.process_frame
		if not is_instance_valid(http): return [HTTPRequest.RESULT_REQUEST_FAILED, 0, PackedStringArray(), PackedByteArray()]
		var received := http.get_downloaded_bytes()
		if received != seen: seen = received; moved_at = Time.get_ticks_msec()
		elif Time.get_ticks_msec() - moved_at > stall_ms and outcome.is_empty():
			var stage := http.get_http_client_status()
			http.cancel_request()
			var never_connected := stage in [HTTPClient.STATUS_DISCONNECTED, HTTPClient.STATUS_RESOLVING, HTTPClient.STATUS_CONNECTING, HTTPClient.STATUS_CANT_RESOLVE, HTTPClient.STATUS_CANT_CONNECT]
			return [HTTPRequest.RESULT_CANT_CONNECT if never_connected else HTTPRequest.RESULT_TIMEOUT, 0, PackedStringArray(), PackedByteArray()]
	return outcome

static func load_art(id: String, tree: SceneTree) -> Texture2D:
	if not valid_id(id): return null
	if textures.has(id): return textures[id]
	if running.has(id):
		while running.has(id): await tree.process_frame
		return textures.get(id)
	if int(failures.get(id, 0)) > Time.get_ticks_msec(): return null
	running[id] = true
	var bundled := "res://data/art/"+id+".bin"
	var cached := directory.path_join(id+".png")
	var local := bundled if FileAccess.file_exists(bundled) else cached if FileAccess.file_exists(cached) else ""
	var bytes := PackedByteArray()
	if local.is_empty(): bytes = await download("data/art/"+id+".bin", 5*1024*1024, tree)
	# Reading, hashing, decoding and scaling run on a worker thread: a library page opens hundreds of pictures at once.
	var job := {"path":local, "bytes":bytes, "id":id, "picture":null}
	var task := WorkerThreadPool.add_task(_decode.bind(job), false, "card art")
	while not WorkerThreadPool.is_task_completed(task): await tree.process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	running.erase(id)
	var picture: Image = job.picture
	if picture == null:
		failures[id] = Time.get_ticks_msec()+30000
		return null
	if local.is_empty():
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(directory))
		var file := FileAccess.open(cached, FileAccess.WRITE)
		if file: file.store_buffer(bytes)
	if textures.size() >= 96: textures.erase(textures.keys()[0])
	textures[id] = ImageTexture.create_from_image(picture)
	return textures[id]

## Worker-thread half of load_art: the picture, verified against its id and scaled to at most 512 px, or null.
static func _decode(job: Dictionary) -> void:
	var bytes: PackedByteArray = FileAccess.get_file_as_bytes(job.path) if not str(job.path).is_empty() else job.bytes
	# A failed download arrives empty; hashing nothing only logs an engine error per picture.
	if bytes.size() < 33: return
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	digest.update(bytes)
	var picture := Image.new()
	if bytes.size() < 33 or digest.finish().hex_encode() != job.id or picture.load_png_from_buffer(bytes) != OK or picture.get_width() > 1024 or picture.get_height() > 1024: return
	if maxi(picture.get_width(), picture.get_height()) > 512:
		var scale := 512.0/maxi(picture.get_width(), picture.get_height())
		picture.resize(maxi(1, int(picture.get_width()*scale)), maxi(1, int(picture.get_height()*scale)), Image.INTERPOLATE_LANCZOS)
	job.picture = picture
