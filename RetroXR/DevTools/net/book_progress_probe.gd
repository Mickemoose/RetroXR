## book_progress_probe: checks read progress between a streamed book and a real Komga,
## reading Komga's REST API after each step. A fresh book opens at Komga's page, two
## turns make one write, the last page marks the book completed, and a restored room
## yields to a page Komga moved to elsewhere. It runs headless.
## It replaces komga_config.json for the run and restores it, so use a scratch data
## root (USERPROFILE). Komga keeps whatever progress the last step left.
##
##   "$godot" --headless --path RetroXR res://DevTools/net/book_progress_probe.tscn -- \
##       --url=http://127.0.0.1:25611 --key-file=<file holding an API key> \
##       --book=<Komga book id> --pages=<its page count, 8 or more> [--start=3]
extends Node

const BOOK_SCENE := preload("res://Scenes/Objects/media/pdf_book.tscn")

var _cfg := KomgaConfig.new()
var _book_id := ""
var _failed := 0


func _ready() -> void:
	get_tree().create_timer(120.0).timeout.connect(func() -> void:
		print("[progress_probe] GAVE UP after 120 s")
		get_tree().quit(1))
	var url := ""
	var key := ""
	var pages := 0
	var start := 3
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--url="):
			url = arg.substr(6)
		elif arg.begins_with("--key-file="):
			key = FileAccess.get_file_as_string(arg.substr(11)).strip_edges()
		elif arg.begins_with("--book="):
			_book_id = arg.substr(7)
		elif arg.begins_with("--pages="):
			pages = arg.substr(8).to_int()
		elif arg.begins_with("--start="):
			start = arg.substr(8).to_int()
	if url.is_empty() or key.is_empty() or _book_id.is_empty() or pages < 8:
		print("[progress_probe] needs --url, --key-file, --book and --pages (8 or more)")
		get_tree().quit(2)
		return
	var cfg_path := KomgaConfig.config_path()
	var saved: Variant = FileAccess.get_file_as_bytes(cfg_path) if FileAccess.file_exists(cfg_path) else null
	_cfg.enabled = true
	_cfg.base_url = KomgaConfig.normalize_url(url)
	_cfg.api_key = key
	_cfg.save_config()
	await _run(pages, start)
	if saved == null:
		DirAccess.remove_absolute(cfg_path)
	else:
		var f := FileAccess.open(cfg_path, FileAccess.WRITE)
		f.store_buffer(saved)
		f.close()
	print("[progress_probe] done: %d failed steps" % _failed)
	get_tree().quit(0 if _failed == 0 else 1)


func _run(pages: int, start: int) -> void:
	var path := KomgaPages.path_for(_book_id, pages, "/opds/v1.2/books/%s/pages/{pageNumber}?convert=jpeg" % _book_id)

	# 1. Komga holds page `start` (from 1), as if read in Komga's own reader.
	var patched: Dictionary = await _send(HTTPClient.METHOD_PATCH, "/read-progress", {"page": start})
	_check(patched.ok, "Komga took page %d as the book's progress (HTTP %d)" % [start, int(patched.code)])
	var book := await _spawn(path, {})
	var want := book._spread_of_progress(start - 1)
	_check(book._page_count == pages and int(book._state) == int(want.state) and book._current_leaf == int(want.leaf),
		"a fresh book opens with Komga's page %d in view (state %d, leaf %d)" % [start, book._state, book._current_leaf])

	# 2. Two turns, one write, of the page in view.
	book.turn_page_forward()
	book.turn_page_forward()
	var in_view := book._server_progress_of(int(book._state), book._current_leaf)
	await _wait(func() -> bool: return not book._remote.progress.is_busy(), 8.0)
	var held := await _progress()
	_check(int(held.get("page", -1)) == in_view + 1 and not bool(held.get("completed", true)),
		"after two turns Komga holds page %d, the page in view (it says %s)" % [in_view + 1, str(held)])

	# 3. The last page in view: completed.
	book.set_page(PDFBook.BookState.LAST_PAGE, book._leaf_count - 1)
	await _wait(func() -> bool: return not book._remote.progress.is_busy(), 8.0)
	held = await _progress()
	_check(bool(held.get("completed", false)), "the last page in view marks the book completed in Komga (%s)" % str(held))

	# 4. Komga moves elsewhere after the room was saved, so Komga's page wins on restore.
	var moved := pages - 1
	book.set_page(PDFBook.BookState.OPEN, 0)
	await _wait(func() -> bool: return not book._remote.progress.is_busy(), 8.0)
	var entry := ScenePersistence.new().serialize_node(book, 1, {})
	print("[progress_probe] the room saved the book at leaf %d with Komga last confirmed at %d" % [
		int(entry.get("page_leaf", -1)), int(entry.get("server_progress", -9))])
	book.queue_free()
	await get_tree().process_frame
	patched = await _send(HTTPClient.METHOD_PATCH, "/read-progress", {"page": moved})
	_check(patched.ok, "Komga moved to page %d elsewhere (HTTP %d)" % [moved, int(patched.code)])
	book = await _spawn(path, entry)
	want = book._spread_of_progress(moved - 1)
	_check(int(book._state) == int(want.state) and book._current_leaf == int(want.leaf),
		"the restored book opens at Komga's page %d, not the room's (state %d, leaf %d)" % [moved,
			book._state, book._current_leaf])
	await get_tree().create_timer(3.0).timeout
	held = await _progress()
	_check(int(held.get("page", -1)) == moved, "and Komga still holds page %d (%s)" % [moved, str(held)])
	book.queue_free()
	await get_tree().process_frame


func _spawn(path: String, entry: Dictionary) -> PDFBook:
	var book: PDFBook
	if entry.is_empty():
		book = BOOK_SCENE.instantiate() as PDFBook
		book.pdf_path = path
	else:
		book = ScenePersistence.new().deserialize_object(entry) as PDFBook
	book.freeze = true
	add_child(book)
	await _wait(func() -> bool: return book._page_count > 0 and book._remote != null and book._remote.progress != null, 20.0)
	return book


func _progress() -> Dictionary:
	var res: Dictionary = await BookServerHttp.send(self, _cfg.base_url + "/api/v1/books/" + _book_id,
		_cfg.auth_headers())
	if not res.ok or not (res.data is Dictionary):
		return {}
	var read: Variant = (res.data as Dictionary).get("readProgress", null)
	return read if read is Dictionary else {}


func _send(method: int, tail: String, body: Dictionary) -> Dictionary:
	return await BookServerHttp.send(self, _cfg.base_url + "/api/v1/books/" + _book_id + tail,
		_cfg.auth_headers(), method, body)


func _check(ok: bool, what: String) -> void:
	print("[progress_probe] %s  %s" % ["PASS" if ok else "FAIL", what])
	if not ok:
		_failed += 1


func _wait(condition: Callable, seconds: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000.0)
	while not bool(condition.call()):
		if Time.get_ticks_msec() > deadline:
			return false
		await get_tree().process_frame
	return true
