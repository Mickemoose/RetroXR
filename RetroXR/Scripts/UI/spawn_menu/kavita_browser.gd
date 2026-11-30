## Kavita on the Books tab: the libraries as tiles, then a library's series and
## a series' books as rows (BookServerBrowser's shape). The connection (server
## and Auth Key) is set under OPTIONS > Books > Kavita.
##
## A comic or PDF opens straight off the server when its title is pressed
## (KavitaPages, nothing downloaded); the download button keeps a copy on the
## device, under the budget set there (KavitaCache). Which way a book reads
## is Kavita's: its reading profile for the series or library, else a Manga
## library reads right to left. A search over the whole server sits on the home
## page.
class_name KavitaBrowser
extends BookServerBrowser

const SERIES_PAGE := 100
## Kavita's LibraryType for Manga (its LibraryDto "type"; Comic is 1, Book 2).
const LIBRARY_MANGA := 0
## Kavita's ReadingDirection (a reading profile's "readingDirection").
const PROFILE_RIGHT_TO_LEFT := 1

var _config := KavitaConfig.new()

## Pages: home | series | search | books
var _libraries: Array = []
var _library := {}
var _series_all: Array = []
var _series := {}
var _books_all: Array = []
## Kavita's reading profiles (/api/reading-profile/all); empty on a server without them.
var _profiles: Array = []
## The search a series was opened from, so Back returns to its results.
var _last_query := ""
var _books_from_search := false


# ── BookServerBrowser ────────────────────────────────────────────────────────

func _server_name() -> String:
	return "Kavita"


func _mark() -> Texture2D:
	return MenuIcons.kavita_mark()


func _make_art() -> BookServerArtCache:
	return KavitaArtCache.new()


func _load_config() -> bool:
	_config.load_config()
	return _config.is_configured()


func _config_identity() -> String:
	return _config.identity()


func _server_url() -> String:
	return _config.base_url


func _setup_art() -> void:
	(_art as KavitaArtCache).setup(_config)


func _forget_server() -> void:
	_libraries.clear()


func _home_is_empty() -> bool:
	return _libraries.is_empty()


func _cache_dir() -> String:
	return "user://kavita_cache/" + _identity.md5_text()


func _budget_bytes() -> int:
	return _config.cache_budget_bytes()


func _search_placeholder() -> String:
	return "Search Kavita…"


func _filter_source() -> Array:
	return _series_all if _page == "series" or _page == "search" else _books_all


func _open_nav(item: Dictionary) -> void:
	_open_series(item)


func _nav_cover(series: Dictionary) -> Texture2D:
	return (_art as KavitaArtCache).get_or_request("series", int(series.get("id", 0)),
		str(series.get("lastChapterAddedUtc", series.get("lastChapterAdded", ""))))


func _book_cover(book: Dictionary) -> Texture2D:
	return (_art as KavitaArtCache).get_or_request("chapter", int(book.id), str(book.revision))


func _book_label(book: Dictionary) -> String:
	return "chapter %d" % int(book.get("id", 0))


func _download(book: Dictionary, on_progress: Callable) -> Dictionary:
	if bool(book.comic):
		return await KavitaClient.fetch_comic_as_cbz(self, _config, int(book.id), int(book.pages),
			str(book.path), on_progress)
	return await KavitaClient.download(self, _config, "/api/Download/chapter?chapterId=%d" % int(book.id),
		str(book.path), on_progress)


## Known when the row was made, from the profiles and the library.
func _reading_direction(book: Dictionary) -> bool:
	return bool(book.get("right_to_left", false))


func _download_failure(res: Dictionary) -> String:
	var code := int(res.get("code", 0))
	return ("the account may not have download permission" if code == 401 or code == 403
		else KavitaClient.describe_error(res))


# ── Pages ────────────────────────────────────────────────────────────────────

func _go_back() -> void:
	if _page == "books" and _books_from_search:
		_show_search(_last_query)
	elif _page == "books":
		_open_library(_library)
	else:
		_show_home()


func _reload_page() -> void:
	match _page:
		"home":
			_libraries.clear()
			_show_home()
		"series":
			_open_library(_library)
		"search":
			_show_search(_last_query)
		"books":
			_open_series(_series)


func _show_home() -> void:
	_set_page("home", "Kavita")
	if not _libraries.is_empty():
		_build_tiles()
		return
	var token := _load_token
	_status.text = "Loading libraries…"
	var res: Dictionary = await KavitaClient.request_json(self, _config, "/api/Library/libraries")
	if token != _load_token:
		return
	if not res.ok or not (res.data is Array):
		_status.text = "Could not load libraries: %s." % KavitaClient.describe_error(res)
		return
	_libraries = res.data
	print("[Kavita] %d librar%s" % [_libraries.size(), "y" if _libraries.size() == 1 else "ies"])
	_build_tiles()
	# Reading profiles say which way a series or a library reads. A server
	# without them (before Kavita 0.8.7) answers 404 and Manga libraries decide.
	var profiles: Dictionary = await KavitaClient.request_json(self, _config, "/api/reading-profile/all")
	_profiles = profiles.data if profiles.ok and profiles.data is Array else []
	print("[Kavita] %d reading profile(s)" % _profiles.size())


func _build_tiles() -> void:
	_status.text = "" if not _libraries.is_empty() else "This Auth Key can see no libraries."
	for library: Dictionary in _libraries:
		_add_tile(str(library.get("name", "Library")), _open_library.bind(library))


## Every series whose name matches, across the libraries this key can see.
func _show_search(query: String) -> void:
	var q := query.strip_edges()
	if q.is_empty():
		return
	_last_query = q
	_set_page("search", "Search: %s" % q)
	_make_list(_build_nav_row, _bind_nav_row)
	_series_all.clear()
	var token := _load_token
	_status.text = "Searching…"
	var res: Dictionary = await KavitaClient.request_json(self, _config,
		"/api/Search/search?queryString=%s&includeChapterAndFiles=false" % q.uri_encode())
	if token != _load_token:
		return
	if not res.ok or not (res.data is Dictionary):
		_status.text = "Search failed: %s." % KavitaClient.describe_error(res)
		return
	# A search result names its series as seriesId; the series page reads id.
	for hit: Dictionary in (res.data as Dictionary).get("series", []):
		_series_all.append({"id": int(hit.get("seriesId", 0)), "name": str(hit.get("name", "")),
			"libraryId": int(hit.get("libraryId", 0)), "libraryName": str(hit.get("libraryName", ""))})
	print("[Kavita] search '%s': %d series" % [q, _series_all.size()])
	_apply_filter()
	_status.text = "" if not _series_all.is_empty() else "Nothing on Kavita matches."


func _library_by_id(id: int) -> Dictionary:
	for library: Dictionary in _libraries:
		if int(library.get("id", 0)) == id:
			return library
	return {}


## Whether Kavita reads a series right to left: a reading profile bound to the
## series, else one bound to its library, else the default profile when it says
## right to left, else whether the library is of the Manga type.
func _right_to_left_for(series_id: int, library: Dictionary) -> bool:
	var library_id := int(library.get("id", 0))
	for key: String in ["seriesIds", "libraryIds"]:
		var want := series_id if key == "seriesIds" else library_id
		if want <= 0:
			continue
		for profile: Dictionary in _profiles:
			var ids: Array = profile.get(key, [])
			# JSON numbers arrive as floats.
			if ids.has(want) or ids.has(float(want)):
				return int(profile.get("readingDirection", 0)) == PROFILE_RIGHT_TO_LEFT
	for profile: Dictionary in _profiles:
		if int(profile.get("kind", -1)) == 0 and int(profile.get("readingDirection", 0)) == PROFILE_RIGHT_TO_LEFT:
			return true
	return int(library.get("type", -1)) == LIBRARY_MANGA


func _open_library(library: Dictionary) -> void:
	_library = library
	_set_page("series", str(library.get("name", "Library")), "Filter series…")
	_make_list(_build_nav_row, _bind_nav_row)
	_series_all.clear()
	var token := _load_token
	_status.text = "Loading series…"
	# Pages of a hundred, the list filling as each lands: a large library is
	# thousands of series.
	var page := 1
	var filter := {"statements": [{"field": 19, "comparison": 0, "value": str(int(library.get("id", 0)))}],
		"combination": 0}
	while true:
		var res: Dictionary = await KavitaClient.request_json(self, _config,
			"/api/Series/all-v2?pageNumber=%d&pageSize=%d" % [page, SERIES_PAGE], HTTPClient.METHOD_POST, filter)
		if token != _load_token:
			return
		if not res.ok or not (res.data is Array):
			_status.text = "Could not load series: %s." % KavitaClient.describe_error(res)
			return
		_series_all.append_array(res.data)
		_apply_filter()
		if (res.data as Array).size() < SERIES_PAGE:
			break
		page += 1
	print("[Kavita] %s: %d series (library type %s%s)" % [_title.text, _series_all.size(),
		str(library.get("type", "?")), ", manga: right to left" if int(library.get("type", -1)) == LIBRARY_MANGA else ""])
	_status.text = "" if not _series_all.is_empty() else "No series in this library."


func _open_series(series: Dictionary) -> void:
	_books_from_search = _page == "search"
	if series.has("libraryId"):
		var library := _library_by_id(int(series["libraryId"]))
		if not library.is_empty():
			_library = library
	_series = series
	_set_page("books", str(series.get("name", "Series")), "Filter books…")
	_make_list(_build_book_row, _bind_book_row)
	_books_all.clear()
	var token := _load_token
	_status.text = "Loading books…"
	var res: Dictionary = await KavitaClient.request_json(self, _config,
		"/api/Series/volumes?seriesId=%d" % int(series.get("id", 0)))
	if token != _load_token:
		return
	if not res.ok or not (res.data is Array):
		_status.text = "Could not load books: %s." % KavitaClient.describe_error(res)
		return
	var skipped := 0
	for volume: Dictionary in res.data:
		for chapter: Dictionary in volume.get("chapters", []):
			var book := _book_of(volume, chapter)
			if book.is_empty():
				skipped += 1
			else:
				_books_all.append(book)
	print("[Kavita] %s: %d books, %d in a format the reader cannot open" % [_title.text, _books_all.size(), skipped])
	_apply_filter()
	if _books_all.is_empty():
		_status.text = "No books here that RetroXR can open."


## One row's worth of a chapter, or {} for a format the reader cannot open.
func _book_of(volume: Dictionary, chapter: Dictionary) -> Dictionary:
	var files: Array = chapter.get("files", [])
	if files.is_empty() or not (files[0] is Dictionary):
		return {}
	var ext := str((files[0] as Dictionary).get("extension", "")).trim_prefix(".").to_lower()
	var comic := ext in COMIC_ARCHIVES or (ext == "cbz" and files.size() > 1)
	if not comic and (ext not in FILE_FORMATS or files.size() != 1):
		return {}
	var bytes := 0
	for f: Variant in files:
		if f is Dictionary:
			bytes += int((f as Dictionary).get("bytes", 0))
	var id := int(chapter.get("id", 0))
	var revision := "%d:%s" % [bytes, str(chapter.get("lastModifiedUtc", ""))]
	var saved_ext := "cbz" if comic else ext
	return {
		"id": id,
		"key": str(id),
		"name": _book_name(volume, chapter),
		"comic": comic,
		"source_ext": ext,
		"bytes": bytes,
		"pages": int(chapter.get("pages", 0)),
		"revision": revision,
		"right_to_left": _right_to_left_for(int(_series.get("id", 0)), _library),
		# Kavita serves a comic's or a PDF's pages as images: those read without downloading.
		"streams": comic or ext == "cbz" or ext == "pdf",
		# The file's name tells this chapter from another server's chapter of the same id.
		"stream_path": KavitaPages.path_for(id, str((files[0] as Dictionary).get("filePath", ""))),
		"path": _cache_dir().path_join("%d-%s.%s" % [id, revision.md5_text(), saved_ext]),
	}


func _book_name(volume: Dictionary, chapter: Dictionary) -> String:
	for key: String in ["titleName", "title"]:
		var t := str(chapter.get(key, "")).strip_edges()
		# A book that is a whole volume (a comic's trade) gets Kavita's stand-in
		# chapter, whose title is its number, -100000: that says nothing.
		if _says_something(t):
			return t
	var parts: PackedStringArray = []
	var vol := str(volume.get("name", "")).strip_edges()
	if _says_something(vol):
		parts.append("Volume " + vol)
	var number := str(chapter.get("range", chapter.get("number", ""))).strip_edges()
	if _says_something(number):
		parts.append("Chapter " + number)
	return " · ".join(parts) if not parts.is_empty() else str(_series.get("name", "Book"))


## False for an empty name or one of Kavita's stand-in numbers: -100000 for a
## loose chapter or volume, 100000 for its specials, and 0.
static func _says_something(text: String) -> bool:
	if text.is_empty():
		return false
	if text.is_valid_float():
		var n := absf(text.to_float())
		return n > 0.0 and n < 100000.0
	return true
