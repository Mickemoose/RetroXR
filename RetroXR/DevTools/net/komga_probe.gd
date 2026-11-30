## komga_probe: photographs the Komga browser and Komga books in the room against a
## real Komga server. It walks the catalog, a library, a series and a search, downloads
## the EPUB and PDF, and opens streamed and downloaded books and a right-to-left manga.
## Run it windowed, never --headless, because the dummy renderer returns blank images.
##
##   "$godot" --path RetroXR --resolution 320x240 --position 20,20 \
##       res://DevTools/net/komga_probe.tscn -- --url=http://127.0.0.1:25600 \
##       --key-file=<file holding an API key> --out=<dir> [--basic=<user> --pass-file=<file>]
##
## It replaces komga_config.json for the run and restores it, so use a scratch data root
## (USERPROFILE). The library needs the series "Test Comic" (CBZ), "Test Manuals" (PDF),
## "Alice in Wonderland" (EPUB) and "Test Manga" (a right-to-left CBZ).
extends Node3D

const BOOK_SCENE := preload("res://Scenes/Objects/media/pdf_book.tscn")
const MENU_SIZE := Vector2i(1100, 900)
const ROOM_SIZE := Vector2i(1000, 700)

var _out := ""
var _menu_vp: SubViewport
var _room_vp: SubViewport
var _cam: Camera3D
var _browser: KomgaBrowser
var _shots := 0
var _failed := 0


func _ready() -> void:
	get_tree().create_timer(300.0).timeout.connect(func() -> void:
		print("[komga_probe] GAVE UP after 300 s")
		get_tree().quit(1))
	var url := ""
	var key := ""
	var user := ""
	var password := ""
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--url="):
			url = arg.substr(6)
		elif arg.begins_with("--key-file="):
			key = FileAccess.get_file_as_string(arg.substr(11)).strip_edges()
		elif arg.begins_with("--basic="):
			user = arg.substr(8)
		elif arg.begins_with("--pass-file="):
			password = FileAccess.get_file_as_string(arg.substr(12)).strip_edges()
		elif arg.begins_with("--out="):
			_out = arg.substr(6)
	if url.is_empty() or (key.is_empty() and user.is_empty()) or _out.is_empty():
		print("[komga_probe] needs --url, --key-file (or --basic and --pass-file) and --out")
		get_tree().quit(2)
		return
	DirAccess.make_dir_recursive_absolute(_out)
	var cfg_path := KomgaConfig.config_path()
	var saved: Variant = FileAccess.get_file_as_bytes(cfg_path) if FileAccess.file_exists(cfg_path) else null
	var cfg := KomgaConfig.new()
	cfg.enabled = true
	cfg.base_url = KomgaConfig.normalize_url(url)
	if user.is_empty():
		cfg.api_key = key
	else:
		cfg.auth_mode = KomgaConfig.AUTH_BASIC
		cfg.username = user
		cfg.password = password
	cfg.save_config()
	print("[komga_probe] server %s, sign-in %s, pictures to %s" % [cfg.base_url, cfg.auth_mode, _out])
	_build_menu()
	_build_room()
	await _menu_leg()
	await _room_leg()
	if saved == null:
		DirAccess.remove_absolute(cfg_path)
	else:
		var f := FileAccess.open(cfg_path, FileAccess.WRITE)
		f.store_buffer(saved)
		f.close()
	print("[komga_probe] done: %d pictures, %d failed steps" % [_shots, _failed])
	get_tree().quit(0 if _failed == 0 else 1)


# -- The browser --------------------------------------------------------------

func _build_menu() -> void:
	_menu_vp = SubViewport.new()
	_menu_vp.size = MENU_SIZE
	_menu_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_menu_vp.transparent_bg = false
	add_child(_menu_vp)
	var root := Panel.new()
	root.theme = MenuTheme.theme()
	root.size = Vector2(MENU_SIZE)
	var bg := StyleBoxFlat.new()
	bg.bg_color = MenuTheme.color(&"bg")
	bg.bg_color.a = 1.0
	root.add_theme_stylebox_override("panel", bg)
	_menu_vp.add_child(root)
	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 24)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(scroll)
	var vbox := VBoxContainer.new()
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(vbox)
	_browser = KomgaBrowser.new()
	_browser.notifier = func(_k: String, _i: String, msg: String, _p: float, _s: float) -> void:
		print("[komga_probe] toast: %s" % msg)
	vbox.add_child(_browser)


func _menu_leg() -> void:
	print("[komga_probe] === the browser ===")
	if not await _step(func() -> bool: return _browser._home_items.size() > 0 and _browser._tiles.get_child_count() > 0,
			"the catalog's sections as tiles"):
		return
	await _shot_menu("1_home")
	var libraries := _find(_browser._home_items, "All libraries")
	_browser._open_nav(libraries)
	await _step(func() -> bool: return _browser._items_all.size() > 0 and _idle(), "the libraries")
	await _shot_menu("2_libraries")
	_browser._open_nav(_find(_browser._items_all, "Books"))
	await _step(func() -> bool: return _browser._items_all.size() >= 4 and _idle(), "the library's series")
	# Series covers come from the REST API, a few frames behind the rows.
	await get_tree().create_timer(1.5).timeout
	await _shot_menu("3_library_series")
	_browser._open_nav(_find(_browser._items_all, "Test Comic"))
	await _step(func() -> bool: return _browser._items_all.size() > 0 and _idle(), "a series' books")
	await _shot_menu("4_series_books")
	_browser._go_back()
	await _step(func() -> bool: return _find(_browser._items_all, "Test Manuals").size() > 0 and _idle(), "Back to the library")
	_browser._go_back()
	await _step(func() -> bool: return _find(_browser._items_all, "Books").size() > 0 and _idle(), "Back to the libraries")
	_browser._go_back()
	await _step(func() -> bool: return _browser._page == "home" and _browser._tiles.get_child_count() > 0, "Back home")
	_browser._show_search("test")
	await _step(func() -> bool: return _browser._page == "search" and _browser._items_all.size() >= 3 and _idle(), "a search")
	await _shot_menu("5_search")


# -- The books ----------------------------------------------------------------

func _build_room() -> void:
	_room_vp = SubViewport.new()
	_room_vp.size = ROOM_SIZE
	_room_vp.own_world_3d = true
	_room_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_room_vp.msaa_3d = Viewport.MSAA_4X
	add_child(_room_vp)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.16, 0.17, 0.20)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.8, 0.8, 0.85)
	env.ambient_light_energy = 0.7
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	_room_vp.add_child(world_env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-35.0, 20.0, 0.0)
	sun.light_energy = 1.1
	_room_vp.add_child(sun)
	_cam = Camera3D.new()
	_cam.fov = 40.0
	_cam.near = 0.02
	_cam.position = Vector3(0.0, 0.0, 0.85)
	_room_vp.add_child(_cam)


func _room_leg() -> void:
	print("[komga_probe] === the books ===")
	var comic := await _book_row("Test Comic", "Test Comic 01")
	var manual := await _book_row("Test Manuals", "Test Manual")
	var alice := await _book_row("Alice in Wonderland", "Alice's Adventures in Wonderland")
	var manga := await _book_row("Test Manga", "Test Manga v01")
	if not comic.is_empty():
		await _read("cbz_stream", str(comic.stream_path), false, 3)
	if not manual.is_empty():
		await _read("pdf_stream", str(manual.stream_path), false, 2)
	if not manga.is_empty():
		var rtl: bool = await _browser._reading_direction(manga)
		_check(rtl, "Komga says the manga's series reads right to left")
		await _read("manga_rtl_stream", str(manga.stream_path), rtl, 2)
	for book: Dictionary in [manual, alice]:
		if book.is_empty():
			continue
		DirAccess.remove_absolute(str(book.path))
		_browser._enqueue(book)
		await _step(func() -> bool: return FileAccess.file_exists(str(book.path)) and _browser._active_key.is_empty(),
			"%s downloaded" % book.name, 60.0)
	if not alice.is_empty():
		await _book_row("Alice in Wonderland", str(alice.name))
		await _shot_menu("6_downloaded_row")
		await _read("epub_downloaded", str(alice.path), false, 3)
	if not manual.is_empty():
		await _read("pdf_downloaded", str(manual.path), false, 2)


func _book_row(series: String, title: String) -> Dictionary:
	_browser._show_search(series)
	if not await _step(func() -> bool: return _find(_browser._items_all, series).size() > 0 and _idle(),
			"search finds %s" % series):
		return {}
	_browser._open_nav(_find(_browser._items_all, series))
	if not await _step(func() -> bool: return _find(_browser._items_all, title).size() > 0 and _idle(),
			"%s lists %s" % [series, title]):
		return {}
	return _find(_browser._items_all, title)


func _read(label: String, path: String, rtl: bool, turns: int) -> void:
	print("[komga_probe] --- %s: %s" % [label, path])
	var book := BOOK_SCENE.instantiate() as PDFBook
	book.freeze = true
	if rtl:
		book.reading_direction = PDFBook.ReadingDirection.RIGHT_TO_LEFT
	book.pdf_path = path
	_room_vp.add_child(book)
	if not await _step(func() -> bool: return book._page_count > 0, "%s opens" % label, 30.0):
		book.queue_free()
		return
	_frame_book(book)
	await _settle_pages(book)
	await _shot_room("%s_0_shut" % label)
	for i in turns:
		if rtl:
			book.turn_page_backward()
		else:
			book.turn_page_forward()
		await _settle_pages(book)
		await _shot_room("%s_%d_turn" % [label, i + 1])
	print("[komga_probe] %s: %d pages, state %d, leaf %d" % [label, book._page_count, book._state, book._current_leaf])
	book.queue_free()
	await get_tree().process_frame


func _frame_book(book: PDFBook) -> void:
	book.global_transform = Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, 0.0))
	var w := maxf(book._book_width, 0.1)
	_cam.position = Vector3(0.0, 0.0, maxf(0.55, w * 1.35 + 0.25))
	_cam.look_at(Vector3.ZERO, Vector3.UP)


func _settle_pages(book: PDFBook) -> void:
	for i in 240:
		await get_tree().process_frame
		if i > 20 and book._pending_renders.is_empty() and book._upload_queue.is_empty() and not book._is_turning:
			break
	for i in 10:
		await get_tree().process_frame


# -- Helpers ------------------------------------------------------------------

func _find(items: Array, name: String) -> Dictionary:
	for item: Dictionary in items:
		if str(item.get("name", "")) == name:
			return item
	return {}


func _idle() -> bool:
	return not _browser._status.text.ends_with("...")


func _step(cond: Callable, what: String, timeout := 20.0) -> bool:
	var until := Time.get_ticks_msec() + int(timeout * 1000.0)
	while Time.get_ticks_msec() < until:
		if bool(cond.call()):
			print("[komga_probe] ok   %s" % what)
			return true
		await get_tree().process_frame
	_failed += 1
	print("[komga_probe] FAIL %s (status: %s)" % [what, _browser._status.text if is_instance_valid(_browser) else ""])
	return false


func _check(cond: bool, what: String) -> void:
	if cond:
		print("[komga_probe] ok   %s" % what)
	else:
		_failed += 1
		print("[komga_probe] FAIL %s" % what)


func _shot_menu(name: String) -> void:
	for i in 12:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	_save(_menu_vp.get_texture().get_image(), name)


func _shot_room(name: String) -> void:
	await RenderingServer.frame_post_draw
	_save(_room_vp.get_texture().get_image(), name)


func _save(img: Image, name: String) -> void:
	var path := _out.path_join("%02d_%s.png" % [_shots, name])
	_shots += 1
	var err := img.save_png(path)
	print("[komga_probe] picture %s (%dx%d): %s" % [path.get_file(), img.get_width(), img.get_height(), error_string(err)])
