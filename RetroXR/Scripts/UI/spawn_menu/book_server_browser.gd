## A book server on the Books tab, laid out like the Games tab's RomM pages. A subclass
## (KavitaBrowser, OpdsBrowser) fills the pages and says how a book downloads.
## A book row is a Dictionary with `key`, `name`, `path`, `bytes`, `streams`,
## `stream_path`, `comic` and `source_ext`. SpawnView keeps the node across Books tab
## rebuilds, so a download carries on while the tab is repopulated.
class_name BookServerBrowser
extends VBoxContainer

## `path` is a downloaded file or a stream.
signal book_selected(path: String, right_to_left: bool)

const ROW_HEIGHT := 100
const TILE_MIN_WIDTH := 250.0
const FILE_FORMATS := ["epub", "pdf", "cbz"]
## Saved as CBZ from the server's page images, because the reader opens no RAR or 7z.
const COMIC_ARCHIVES := ["cbr", "cb7", "cbt", "rar", "7z", "zip"]

## (key, icon, msg, progress, seconds), set by SpawnView.
var notifier: Callable = Callable()

var _identity := ""
var _art: BookServerArtCache
var _back: Button
var _title: Label
var _reload: Button
var _filter: LineEdit
var _search_row: HBoxContainer
var _search: LineEdit
var _status: Label
var _tiles: GridContainer
var _list: VirtualRowList

var _page := "home"
var _rows: Array = []
## Bumped on every page change, so a reply for a page already left is dropped.
var _load_token := 0

var _queue: Array[Dictionary] = []
var _active_key := ""
var _active_pct := 0
var _active_text := "0%"
var _active_mb := -1
var _delete_armed := ""


# -- What a server's subclass says -------------------------------------------

func _server_name() -> String:
	return "the server"


func _tag() -> String:
	return _server_name()


func _mark() -> Texture2D:
	return null


func _make_art() -> BookServerArtCache:
	return BookServerArtCache.new()


func _load_config() -> bool:
	return false


func _config_identity() -> String:
	return ""


## The server's address for log lines, which must hold no credential.
func _server_url() -> String:
	return ""


func _setup_art() -> void:
	pass


func _cache_dir() -> String:
	return ""


func _budget_bytes() -> int:
	return 0


func _show_home() -> void:
	_set_page("home", _server_name())


func _go_back() -> void:
	_show_home()


func _reload_page() -> void:
	_show_home()


func _show_search(_query: String) -> void:
	pass


func _can_search() -> bool:
	return true


func _search_placeholder() -> String:
	return "Search " + _server_name() + "..."


func _filter_source() -> Array:
	return []


func _open_nav(_item: Dictionary) -> void:
	pass


func _nav_cover(_item: Dictionary) -> Texture2D:
	return null


func _book_cover(_book: Dictionary) -> Texture2D:
	return null


func _book_label(book: Dictionary) -> String:
	return "book %s" % str(book.get("key", ""))


## `on_progress(done, total)` takes bytes, or pages for a comic built from its pages.
func _download(_book: Dictionary, _on_progress: Callable) -> Dictionary:
	await get_tree().process_frame
	return {"ok": false, "code": 0, "error": "this server cannot download", "data": null}


func _download_failure(res: Dictionary) -> String:
	return str(res.get("error", "no reply"))


func _reading_direction(book: Dictionary) -> bool:
	await get_tree().process_frame
	return bool(book.get("right_to_left", false))


# -- Setup -------------------------------------------------------------------

func _ready() -> void:
	add_theme_constant_override("separation", 8)
	_art = _make_art()
	add_child(_art)
	_art.art_ready.connect(func(_key: String, _tex: Texture2D) -> void:
		if is_instance_valid(_list):
			_list.rebind_visible())

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	add_child(header)
	_back = Button.new()
	_back.add_theme_font_override("font", MenuIcons.symbols())
	_back.text = "%s  Back" % String.chr(MenuIcons.BACK)
	_back.custom_minimum_size = Vector2(150, 52)
	_back.add_theme_font_size_override("font_size", 20)
	_back.pressed.connect(_go_back)
	header.add_child(_back)
	var mark := TextureRect.new()
	mark.texture = _mark()
	mark.custom_minimum_size = Vector2(40, 40)
	mark.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	mark.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	mark.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mark.visible = mark.texture != null
	header.add_child(mark)
	_title = Label.new()
	_title.theme_type_variation = &"HeaderLabel"
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_title.clip_text = true
	header.add_child(_title)
	_reload = Button.new()
	_reload.text = String.chr(MenuIcons.RETRY)
	_reload.add_theme_font_override("font", MenuIcons.symbols())
	_reload.add_theme_font_size_override("font_size", 22)
	_reload.custom_minimum_size = Vector2(64, 52)
	_reload.tooltip_text = "Reload from " + _server_name()
	_reload.pressed.connect(_reload_page)
	header.add_child(_reload)
	add_child(HSeparator.new())

	_filter = LineEdit.new()
	_filter.clear_button_enabled = true
	_filter.custom_minimum_size = Vector2(0, 52)
	_filter.add_theme_font_size_override("font_size", 20)
	_filter.text_changed.connect(func(_t: String) -> void: _apply_filter())
	add_child(_filter)

	_search_row = HBoxContainer.new()
	_search_row.add_theme_constant_override("separation", 8)
	add_child(_search_row)
	_search = LineEdit.new()
	_search.placeholder_text = _search_placeholder()
	_search.clear_button_enabled = true
	_search.custom_minimum_size = Vector2(0, 52)
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search.add_theme_font_size_override("font_size", 20)
	_search.text_submitted.connect(_show_search)
	_search_row.add_child(_search)
	var go := Button.new()
	go.text = "Search"
	go.add_theme_font_size_override("font_size", 20)
	go.custom_minimum_size = Vector2(120, 52)
	go.pressed.connect(func() -> void: _show_search(_search.text))
	_search_row.add_child(go)

	_status = Label.new()
	_status.theme_type_variation = &"HintLabel"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_status)

	_tiles = GridContainer.new()
	_tiles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tiles.add_theme_constant_override("h_separation", 10)
	_tiles.add_theme_constant_override("v_separation", 10)
	add_child(_tiles)
	resized.connect(func() -> void:
		_tiles.columns = maxi(1, int(size.x / TILE_MIN_WIDTH)))
	refresh()


## SpawnView calls this on every Books tab build, so a change under OPTIONS shows at once.
func refresh() -> void:
	visible = _load_config()
	if not visible:
		return
	var identity := _config_identity()
	if identity != _identity:
		_identity = identity
		_setup_art()
		_forget_server()
		print("[%s] browsing %s" % [_tag(), _server_url()])
		_show_home()
	elif _page == "home" and _home_is_empty():
		_show_home()


func _forget_server() -> void:
	pass


func _home_is_empty() -> bool:
	return _tiles.get_child_count() == 0


func _notify(key: String, icon: String, msg: String, progress: float = -1.0, seconds: float = 0.0) -> void:
	if notifier.is_valid():
		notifier.call(key, icon, msg, progress, seconds)


func _toast_key(book: Dictionary) -> String:
	return "%s:dl:%s" % [_server_name().to_lower(), str(book.key)]


# -- Pages --------------------------------------------------------------------

func _set_page(page: String, title: String, filter_hint := "") -> void:
	_page = page
	_load_token += 1
	_title.text = title
	_back.visible = page != "home"
	_filter.visible = not filter_hint.is_empty()
	_filter.text = ""
	_filter.placeholder_text = filter_hint
	_search_row.visible = page == "home" and _can_search()
	_tiles.visible = page == "home"
	for child in _tiles.get_children():
		child.queue_free()
	if is_instance_valid(_list):
		_list.queue_free()
	_list = null
	_rows.clear()
	_status.text = ""


func _add_tile(text: String, on_press: Callable) -> Button:
	var btn := Button.new()
	btn.theme_type_variation = &"Tile"
	btn.add_theme_font_override("font", MenuIcons.symbols())
	var mark := _mark()
	if mark != null:
		btn.icon = mark
		btn.add_theme_constant_override("icon_max_width", 48)
		btn.text = "  " + text
	else:
		btn.text = "%s  %s" % [String.chr(MenuIcons.BOOK), text]
	btn.add_theme_font_size_override("font_size", 22)
	btn.custom_minimum_size = Vector2(0, 96)
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.clip_text = true
	btn.pressed.connect(on_press)
	_tiles.columns = maxi(1, int(size.x / TILE_MIN_WIDTH))
	_tiles.add_child(btn)
	return btn


func _apply_filter() -> void:
	var needle := _filter.text.strip_edges().to_lower()
	_rows.clear()
	for item: Dictionary in _filter_source():
		if needle.is_empty() or str(item.get("name", "")).to_lower().contains(needle):
			_rows.append(item)
	if is_instance_valid(_list):
		_list.set_row_count(_rows.size())
		_list.rebind_visible()


# -- Rows, the RomM list's shape ----------------------------------------------

func _make_list(builder: Callable, binder: Callable) -> void:
	_list = VirtualRowList.new()
	_list.row_height = ROW_HEIGHT
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.set_row_builder(builder)
	_list.set_row_binder(binder)
	add_child(_list)


func _cover_rect() -> TextureRect:
	var cover := TextureRect.new()
	cover.name = "Cover"
	cover.custom_minimum_size = Vector2(72, 96)
	cover.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	cover.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	cover.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return cover


func _title_button() -> MarqueeButton:
	var main := MarqueeButton.create("", 22)
	main.name = "Main"
	main.custom_minimum_size = Vector2(0, ROW_HEIGHT)
	main.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return main


func _build_nav_row() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.add_child(_cover_rect())
	row.add_child(_title_button())
	return row


func _bind_nav_row(row: Control, index: int) -> void:
	if index < 0 or index >= _rows.size():
		return
	var item: Dictionary = _rows[index]
	var main := row.get_node("Main") as MarqueeButton
	_disconnect_all(main.pressed)
	main.set_marquee_text("  " + str(item.get("name", "Untitled")))
	main.pressed.connect(_open_nav.bind(item))
	(row.get_node("Cover") as TextureRect).texture = _nav_cover(item)


func _build_book_row() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var state := Button.new()
	state.name = "State"
	state.custom_minimum_size = Vector2(76, ROW_HEIGHT)
	state.add_theme_font_override("font", MenuIcons.symbols())
	state.add_theme_font_size_override("font_size", 40)
	row.add_child(state)
	var pct := Label.new()
	pct.name = "Pct"
	pct.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pct.add_theme_font_size_override("font_size", 15)
	pct.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	pct.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	pct.offset_top = -32
	pct.offset_bottom = -14
	pct.visible = false
	state.add_child(pct)
	row.add_child(_cover_rect())
	row.add_child(_title_button())
	return row


func _bind_book_row(row: Control, index: int) -> void:
	if index < 0 or index >= _rows.size():
		return
	_bind_book(row, _rows[index])


## A list that mixes both kinds builds book rows and binds each item with this or _bind_nav_row.
func _bind_book(row: Control, book: Dictionary) -> void:
	var key := str(book.key)
	var path := str(book.path)
	var state := row.get_node("State") as Button
	var pct := state.get_node("Pct") as Label
	var main := row.get_node("Main") as MarqueeButton
	_disconnect_all(state.pressed)
	_disconnect_all(main.pressed)
	state.visible = true
	state.disabled = false
	state.flat = false
	main.tooltip_text = ""
	main.set_marquee_text("  " + str(book.name))
	(row.get_node("Cover") as TextureRect).texture = _book_cover(book)
	var size_text := ByteSize.human(int(book.get("bytes", 0))) if int(book.get("bytes", 0)) > 0 else ""
	var from := "Download from %s%s" % [_server_name(), " (%s)" % size_text if not size_text.is_empty() else ""]

	pct.visible = false
	var queued := _queue.any(func(j: Dictionary) -> bool: return str(j.key) == key)
	if key == _active_key or queued:
		state.add_theme_font_size_override("font_size", 40)
		state.text = String.chr(MenuIcons.BUSY)
		state.add_theme_color_override("font_color", MenuIcons.TINT_BUSY)
		state.tooltip_text = "Downloading" if key == _active_key else "Waiting to download"
		pct.visible = true
		pct.add_theme_color_override("font_color", MenuIcons.TINT_BUSY)
		pct.text = _active_text if key == _active_key else "…"
	elif FileAccess.file_exists(path):
		state.add_theme_font_size_override("font_size", 40)
		state.text = String.chr(MenuIcons.DELETE)
		var armed := _delete_armed == key
		state.add_theme_color_override("font_color", MenuIcons.TINT_WARN if armed else MenuIcons.TINT_DELETE)
		state.tooltip_text = "Press again to delete" if armed else "Delete the copy on this device"
		state.pressed.connect(_on_delete_pressed.bind(book))
		main.tooltip_text = "Open the copy on this device"
		main.pressed.connect(_open_book.bind(book, path))
	else:
		state.add_theme_font_size_override("font_size", 44)
		state.text = String.chr(MenuIcons.DOWNLOAD)
		state.add_theme_color_override("font_color", MenuIcons.TINT_DOWNLOAD)
		state.tooltip_text = from
		state.pressed.connect(_enqueue.bind(book))
		if bool(book.get("streams", false)):
			main.tooltip_text = "Read from %s without downloading" % _server_name()
			main.pressed.connect(_open_book.bind(book, str(book.stream_path)))
		else:
			main.tooltip_text = from
			main.pressed.connect(_enqueue.bind(book))


## Lets a subclass hand what its listing knew, such as a feed's read progress, to the page source.
func _before_stream(_book: Dictionary, _path: String) -> void:
	pass


func _open_book(book: Dictionary, path: String) -> void:
	var streamed := BookServers.is_remote(path)
	if not streamed:
		BookServerCache.touch(path, _tag() + "Cache")
	var rtl: bool = await _reading_direction(book)
	if streamed:
		_before_stream(book, path)
	print("[%s] opening %s %s%s" % [_tag(), _book_label(book),
		"streamed" if streamed else "from the device", ", right to left" if rtl else ""])
	book_selected.emit(path, rtl)


## The budget never removes a book that is open in the room.
static func open_book_paths(any: Node) -> PackedStringArray:
	var out := PackedStringArray()
	if any == null or not any.is_inside_tree():
		return out
	for n: Node in any.get_tree().root.find_children("*", "RigidBody3D", true, false):
		if n is PDFBook:
			out.append(str((n as PDFBook).pdf_path))
	return out


static func _disconnect_all(sig: Signal) -> void:
	for c: Dictionary in sig.get_connections():
		sig.disconnect(c["callable"])


func _on_delete_pressed(book: Dictionary) -> void:
	var key := str(book.key)
	if _delete_armed != key:
		# Two presses, because a row's trash glyph is a reach away from its title.
		_delete_armed = key
		_list.rebind_visible()
		get_tree().create_timer(3.0).timeout.connect(func() -> void:
			if _delete_armed == key:
				_delete_armed = ""
				if is_instance_valid(_list):
					_list.rebind_visible())
		return
	_delete_armed = ""
	var err := DirAccess.remove_absolute(str(book.path))
	print("[%s] deleted %s's copy (%s): %s" % [_tag(), _book_label(book), book.path, error_string(err)])
	if is_instance_valid(_list):
		_list.rebind_visible()


# -- Downloads, one at a time -------------------------------------------------

func _enqueue(book: Dictionary) -> void:
	var key := str(book.get("key", ""))
	if key.is_empty() or key == _active_key or _queue.any(func(j: Dictionary) -> bool: return str(j.key) == key):
		return
	_queue.append(book)
	print("[%s] queued %s (%s, %s)" % [_tag(), _book_label(book), book.get("source_ext", "?"),
		ByteSize.human(int(book.get("bytes", 0)))])
	if is_instance_valid(_list):
		_list.rebind_visible()
	_pump()


func _pump() -> void:
	if not _active_key.is_empty() or _queue.is_empty():
		return
	var book: Dictionary = _queue.pop_front()
	_active_key = str(book.key)
	_active_pct = 0
	_active_text = "0%"
	_active_mb = -1
	var key := _toast_key(book)
	var bytes := int(book.get("bytes", 0))
	_notify(key, "⬇", "%s · %s" % [book.name, ByteSize.human(bytes)] if bytes > 0 else str(book.name), 0.0)
	DirAccess.make_dir_recursive_absolute(str(book.path).get_base_dir())
	var res: Dictionary = await _download(book, _on_progress.bind(book, bool(book.get("comic", false))))
	_active_key = ""
	if res.ok:
		print("[%s] %s downloaded to %s" % [_tag(), _book_label(book), book.path])
		_notify(key, "✅", "%s downloaded" % book.name, -1.0, MenuToasts.DWELL_OK)
		BookServerCache.touch(str(book.path), _tag() + "Cache")
		var keep := open_book_paths(self)
		keep.append(str(book.path))
		BookServerCache.evict(_cache_dir(), _budget_bytes(), keep, _tag() + "Cache")
	else:
		var why := _download_failure(res)
		print("[%s] %s failed: %s" % [_tag(), _book_label(book), why])
		_notify(key, "❌", "%s did not download: %s" % [book.name, why], -1.0, MenuToasts.DWELL_FAIL)
	if is_instance_valid(_list):
		_list.rebind_visible()
	_pump()


## Progress arrives every frame, so this acts only when the whole percentage moves.
func _on_progress(done: int, total: int, book: Dictionary, comic: bool) -> void:
	if total <= 0 and not comic:
		total = int(book.get("bytes", 0))
	if total <= 0:
		# With no size from the server or the feed, the toast counts bytes once a megabyte.
		@warning_ignore("integer_division")
		var step := done / (1024 * 1024)
		if step == _active_mb:
			return
		_active_mb = step
		_active_text = ByteSize.human(done)
		_notify(_toast_key(book), "⬇", "%s · %s" % [book.name, ByteSize.human(done)], -1.0)
		if is_instance_valid(_list):
			_list.rebind_visible()
		return
	var frac := clampf(float(done) / float(total), 0.0, 1.0)
	var pct := int(frac * 100.0)
	if pct == _active_pct and done < total:
		return
	_active_pct = pct
	_active_text = "%d%%" % pct
	var amount := ("page %d of %d" % [done, total]) if comic \
		else "%s / %s" % [ByteSize.human(done), ByteSize.human(total)]
	_notify(_toast_key(book), "⬇", "%s · %d%% · %s" % [book.name, pct, amount], frac)
	if is_instance_valid(_list):
		_list.rebind_visible()
