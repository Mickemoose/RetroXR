## Covers for a book server's list, downloaded into the server's cache folder and
## decoded on WorkerThreadPool. A cover's URL and signing headers are never logged.
class_name BookServerArtCache
extends Node


signal art_ready(key: String, texture: Texture2D)

const MAX_CONCURRENT := 4
const DECODE_BUDGET_PER_FRAME := 4
const MAX_TEXTURES := 200

## Decoded covers outlive one browser, which is rebuilt on every Books tab visit.
static var _textures: Dictionary = {}   ## "<identity>|<key>" -> Texture2D
static var _order: Array[String] = []

var _dir := ""
var _identity_md5 := ""
## (url: String) -> PackedStringArray of signing headers.
var _headers_for := Callable()
var _tag := "BookServer"
var _queue: Array[Dictionary] = []
var _active: Dictionary = {}     ## full key -> HTTPRequest
var _decoding: Dictionary = {}   ## full key -> WorkerThreadPool task id
var _decoded: Array[Dictionary] = []
var _decoded_mutex := Mutex.new()
var _dead: Dictionary = {}
var _failed_logged := false


func setup_server(cache_dir: String, identity: String, headers_for: Callable, tag: String) -> void:
	_dir = cache_dir
	_identity_md5 = identity.md5_text()
	_headers_for = headers_for
	_tag = tag
	_failed_logged = false


## Returns null and starts a fetch when the cover is not in memory. art_ready follows.
func get_or_fetch(key: String, url: String, revision := "") -> Texture2D:
	if _dir.is_empty() or key.is_empty() or url.is_empty():
		return null
	var full := "%s|%s" % [_identity_md5, key]
	if _textures.has(full):
		return _textures[full]
	if _dead.has(full) or _active.has(full) or _decoding.has(full):
		return null
	var disk := _disk_path(key, revision)
	if FileAccess.file_exists(disk):
		_start_decode(full, key, disk)
		return null
	for job: Dictionary in _queue:
		if job.full == full:
			return null
	_queue.append({"full": full, "key": key, "url": url, "path": disk})
	return null


func _process(_delta: float) -> void:
	_promote_decoded()
	while _active.size() < MAX_CONCURRENT and not _queue.is_empty():
		_start_fetch(_queue.pop_front())


func _exit_tree() -> void:
	# Every pool task is waited on: one left unclaimed outlives GDScript at quit.
	for full: String in _decoding.keys():
		WorkerThreadPool.wait_for_task_completion(_decoding[full])
	_decoding.clear()
	for http: HTTPRequest in _active.values():
		if is_instance_valid(http):
			http.cancel_request()
	_active.clear()
	_queue.clear()


func _disk_path(key: String, revision: String) -> String:
	var name := key.replace(":", "_").validate_filename()
	if not revision.is_empty():
		name += "_" + revision.md5_text().left(12)
	return _dir.path_join("covers").path_join(name + ".img")


func _start_fetch(job: Dictionary) -> void:
	var disk := str(job.path)
	DirAccess.make_dir_recursive_absolute(disk.get_base_dir())
	var part := disk + ".part"
	var http := HTTPRequest.new()
	http.use_threads = true
	http.max_redirects = 0
	http.timeout = 15.0
	http.download_file = part
	add_child(http)
	_active[job.full] = http
	http.request_completed.connect(
		func(result: int, code: int, _h: PackedStringArray, _b: PackedByteArray) -> void:
			_active.erase(job.full)
			http.queue_free()
			if result != HTTPRequest.RESULT_SUCCESS or code < 200 or code >= 300 \
					or DirAccess.rename_absolute(part, disk) != OK:
				DirAccess.remove_absolute(part)
				_dead[job.full] = true
				# Logged once per browser, because a server with no covers would say it 40 times a page.
				if not _failed_logged:
					_failed_logged = true
					print("[%s] cover %s not fetched (HTTP %d, result %d); its row keeps its title only"
						% [_tag, job.key, code, result])
				return
			_start_decode(job.full, job.key, disk))
	var headers: PackedStringArray = _headers_for.call(str(job.url)) if _headers_for.is_valid() else PackedStringArray()
	if http.request(str(job.url), headers) != OK:
		_active.erase(job.full)
		http.queue_free()
		_dead[job.full] = true


func _start_decode(full: String, key: String, path: String) -> void:
	if _decoding.has(full):
		return
	_decoding[full] = WorkerThreadPool.add_task(_decode_task.bind(full, key, path))


## Runs on a pool thread.
func _decode_task(full: String, key: String, path: String) -> void:
	var img := BookServerHttp.decode_image(FileAccess.get_file_as_bytes(path))
	_decoded_mutex.lock()
	_decoded.append({"full": full, "key": key, "image": img})
	_decoded_mutex.unlock()


func _promote_decoded() -> void:
	for i in DECODE_BUDGET_PER_FRAME:
		_decoded_mutex.lock()
		if _decoded.is_empty():
			_decoded_mutex.unlock()
			return
		var item: Dictionary = _decoded.pop_front()
		_decoded_mutex.unlock()
		var full := str(item.full)
		if _decoding.has(full):
			WorkerThreadPool.wait_for_task_completion(_decoding[full])
			_decoding.erase(full)
		var img: Image = item.image
		if img == null or img.is_empty():
			_dead[full] = true
			continue
		var tex := ImageTexture.create_from_image(img)
		_textures[full] = tex
		_order.append(full)
		while _order.size() > MAX_TEXTURES:
			_textures.erase(_order.pop_front())
		art_ready.emit(str(item.key), tex)
