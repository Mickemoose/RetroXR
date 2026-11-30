## An OPDS 1.2 catalog on the Books tab. A server subclass such as KomgaBrowser makes
## the client, names a book and its stream, and explains refusals. A comic the reader
## cannot open (CBR, CB7, CBT) downloads as a CBZ built from its stream's pages.
class_name OpdsBrowser
extends BookServerBrowser

## Guards against a server whose `next` links never end.
const MAX_FEED_PAGES := 200
const TYPE_FORMATS := {
	"application/epub+zip": "epub",
	"application/pdf": "pdf",
	"application/zip": "cbz",
	"application/x-zip-compressed": "cbz",
	"application/x-cbz": "cbz",
	"application/vnd.comicbook+zip": "cbz",
	"application/x-rar-compressed": "cbr",
	"application/vnd.rar": "cbr",
	"application/x-rar": "cbr",
	"application/x-cbr": "cbr",
	"application/vnd.comicbook-rar": "cbr",
	"application/x-7z-compressed": "cb7",
	"application/x-cb7": "cb7",
	"application/x-tar": "cbt",
	"application/x-cbt": "cbt",
}

var _client: OpdsClient
var _home_feed: OpdsFeed = null
var _home_items: Array = []
var _search_template := ""
## {kind, url, title} of the page showing, and the stack behind it for Back.
var _view := {}
var _stack: Array[Dictionary] = []
var _items_all: Array = []
var _rows_have_books := false
var _rows_have_covers := false


# -- What a server's subclass says -------------------------------------------

func _book_key(entry: Dictionary) -> String:
	return str(entry.get("id", ""))


func _stream_template(stream: Dictionary) -> String:
	return str(stream.get("href", ""))


## Returns "" when this server's books are not streamed and their titles download instead.
func _book_stream_path(_key: String, _pages: int, _template: String) -> String:
	return ""


func _describe(res: Dictionary) -> String:
	return str(res.get("error", "no reply"))


# -- BookServerBrowser --------------------------------------------------------

func _setup_art() -> void:
	_art.setup_server(_cache_dir(), _identity,
		func(url: String) -> PackedStringArray:
			return _client.headers_for(url) if _client != null else PackedStringArray(), _tag())


func _forget_server() -> void:
	_home_feed = null
	_home_items.clear()
	_search_template = ""
	_stack.clear()
	_view = {}


func _home_is_empty() -> bool:
	return _home_items.is_empty()


func _can_search() -> bool:
	return _home_feed == null or not _home_feed.search_link().is_empty()


func _filter_source() -> Array:
	return _items_all


func _nav_cover(item: Dictionary) -> Texture2D:
	return _art.get_or_fetch(str(item.cover_key), str(item.cover), str(item.revision))


func _book_cover(book: Dictionary) -> Texture2D:
	return _art.get_or_fetch(str(book.cover_key), str(book.cover), str(book.revision))


func _download(book: Dictionary, on_progress: Callable) -> Dictionary:
	if bool(book.comic):
		var template := str(book.stream_template)
		var fetch := func(page: int, to_path: String) -> Dictionary:
			return await _client.fetch_page(self, template, page, to_path)
		return await BookServerHttp.pages_to_cbz(fetch, int(book.pages), str(book.path), on_progress,
			_tag(), _book_label(book))
	return await _client.download(self, str(book.href), str(book.path), on_progress)


func _download_failure(res: Dictionary) -> String:
	return _describe(res)


# -- Pages --------------------------------------------------------------------

func _show_home() -> void:
	_stack.clear()
	_view = {}
	_set_page("home", _server_name())
	_items_all.clear()
	_rows_have_books = false
	if not _home_items.is_empty():
		_build_home()
		return
	if _client == null:
		_status.text = "%s is not set up." % _server_name()
		return
	var token := _load_token
	_status.text = "Loading the catalog..."
	var res: Dictionary = await _load_feed(_client.catalog_url, token)
	if token != _load_token:
		return
	if not res.ok:
		_status.text = "Could not load the catalog: %s." % _describe(res)
		return
	_home_feed = res.feed
	_home_items = _items_all.duplicate()
	print("[%s] catalog: %d entries%s" % [_tag(), _home_items.size(),
		", with a search" if not _home_feed.search_link().is_empty() else ""])
	_search_row.visible = _can_search()
	_build_home()


func _build_home() -> void:
	_items_all.clear()
	for item: Dictionary in _home_items:
		if str(item.kind) == "nav":
			_add_tile(str(item.name), _open_nav.bind(item))
		else:
			_items_all.append(item)
	_status.text = "" if not _home_items.is_empty() else "The catalog is empty."
	if not _items_all.is_empty():
		_rows_have_books = true
		_make_list(_build_book_row, _bind_mixed_row)
		_apply_filter()


func _open_nav(item: Dictionary) -> void:
	if not _view.is_empty():
		_stack.append(_view)
	_open_view({"kind": "feed", "url": str(item.url), "title": str(item.name)})


func _go_back() -> void:
	if _stack.is_empty():
		_show_home()
	else:
		_open_view(_stack.pop_back())


func _reload_page() -> void:
	if _page == "home":
		_home_items.clear()
		_home_feed = null
		_show_home()
	else:
		_open_view(_view)


func _show_search(query: String) -> void:
	var q := query.strip_edges()
	if q.is_empty() or _client == null:
		return
	if _search_template.is_empty() and _home_feed != null:
		_status.text = "Searching..."
		var token := _load_token
		_search_template = await _client.search_template(self, _home_feed)
		if token != _load_token:
			return
	if _search_template.is_empty():
		print("[%s] search '%s' not sent: the catalog offers no search" % [_tag(), q])
		_status.text = "%s offers no search." % _server_name()
		return
	# A search starts from the home page, so Back from its results goes there.
	_stack.clear()
	_view = {}
	_open_view({"kind": "search", "url": OpdsFeed.search_url(_search_template, q), "title": "Search: %s" % q})


func _open_view(view: Dictionary) -> void:
	_view = view
	var searching := str(view.kind) == "search"
	_set_page(str(view.kind), str(view.title), "" if searching else "Filter...")
	_items_all.clear()
	_rows_have_books = false
	_rows_have_covers = false
	_make_list(_build_book_row, _bind_mixed_row)
	var token := _load_token
	_status.text = "Searching..." if searching else "Loading..."
	var res: Dictionary = await _load_feed(str(view.url), token)
	if token != _load_token:
		return
	if not res.ok:
		_status.text = "%s: %s." % ["Search failed" if searching else "Could not load this page", _describe(res)]
		return
	var skipped := int(res.skipped)
	print("[%s] %s: %d rows over %d page(s), %d entries the reader cannot open" % [_tag(), _title.text,
		_items_all.size(), int(res.pages), skipped])
	if _items_all.is_empty():
		if searching:
			_status.text = "Nothing on %s matches." % _server_name()
		elif skipped > 0:
			_status.text = "No books here that RetroXR can open."
		else:
			_status.text = "This page is empty."
	else:
		_status.text = ""


## Reads `url` and every page after it, filtering the list as each page lands.
func _load_feed(url: String, token: int) -> Dictionary:
	var next := url
	var seen := {}
	var pages := 0
	var skipped := 0
	var first: OpdsFeed = null
	while not next.is_empty():
		if seen.has(next) or pages >= MAX_FEED_PAGES:
			print("[%s] stopped after %d page(s) of a feed: %s" % [_tag(), pages,
				"a page links back" if seen.has(next) else "too many pages"])
			break
		seen[next] = true
		var res: Dictionary = await _client.fetch_feed(self, next)
		if token != _load_token:
			return {"ok": false, "code": 0, "error": "page left"}
		if not res.ok:
			# A later page failing keeps what the earlier ones gave.
			if pages > 0:
				print("[%s] page %d of a feed failed; showing the %d before it" % [_tag(), pages + 1, pages])
				break
			return res
		var feed: OpdsFeed = res.feed
		if first == null:
			first = feed
		for entry: Dictionary in feed.entries:
			var item := _item_of(entry)
			if item.is_empty():
				skipped += 1
				continue
			if str(item.kind) == "book":
				_rows_have_books = true
			if not str(item.cover).is_empty():
				_rows_have_covers = true
			_items_all.append(item)
		_apply_filter()
		next = feed.next_url()
		pages += 1
	return {"ok": true, "feed": first, "pages": pages, "skipped": skipped}


func _item_of(entry: Dictionary) -> Dictionary:
	if OpdsFeed.is_publication(entry):
		return _book_of(entry)
	var href := OpdsFeed.navigation_href(entry)
	if href.is_empty():
		return {}
	return {
		"kind": "nav",
		"key": str(entry.get("id", "")),
		"name": str(entry.get("title", "Untitled")),
		"url": href,
		"cover": OpdsFeed.cover_href(entry),
		"cover_key": "nav:" + href.md5_text().left(16),
		"revision": str(entry.get("updated", "")),
	}


func _book_of(entry: Dictionary) -> Dictionary:
	var acq := OpdsFeed.acquisition(entry)
	var stream := OpdsFeed.stream(entry)
	var key := _book_key(entry)
	if key.is_empty():
		return {}
	var ext := format_of(str(acq.get("type", "")), str(acq.get("href", "")))
	var pages := int(stream.get("count", -1))
	var template := _stream_template(stream) if not stream.is_empty() else ""
	var stream_path := _book_stream_path(key, pages, template) if pages > 0 and not template.is_empty() else ""
	var downloads := ext in FILE_FORMATS
	# Anything with a page stream can be kept as a CBZ of its pages.
	var comic := not downloads and pages > 0 and not template.is_empty()
	if not downloads and not comic:
		return {}
	var revision := "%s:%d" % [str(entry.get("updated", "")), int(acq.get("length", 0))]
	var saved_ext := ext if downloads else "cbz"
	return {
		"kind": "book",
		"key": key,
		"name": str(entry.get("title", "Book")),
		"href": str(acq.get("href", "")),
		"comic": comic,
		"source_ext": ext if not ext.is_empty() else "pse",
		"bytes": int(acq.get("length", 0)),
		"pages": pages,
		"stream_template": template,
		"streams": not stream_path.is_empty(),
		"stream_path": stream_path,
		"last_read": int(stream.get("last_read", -1)),
		"listed_msec": Time.get_ticks_msec(),
		"revision": revision,
		"cover": OpdsFeed.cover_href(entry),
		"cover_key": "book:" + key,
		"path": _cache_dir().path_join("%s-%s.%s" % [key.validate_filename(), revision.md5_text(), saved_ext]),
	}


## The book opens at the page the feed just listed without asking the server again.
func _before_stream(book: Dictionary, path: String) -> void:
	if int(book.get("last_read", -1)) >= 0:
		OpdsPages.seed_last_read(path, int(book.last_read), int(book.get("pages", 0)),
			int(book.get("listed_msec", 0)))


static func format_of(type: String, href: String) -> String:
	var mime := type.get_slice(";", 0).strip_edges().to_lower()
	if TYPE_FORMATS.has(mime):
		return TYPE_FORMATS[mime]
	var ext := OpdsFeed.path_of(href).get_file().get_extension().to_lower()
	if ext in FILE_FORMATS or ext in ["cbr", "cb7", "cbt"]:
		return ext
	return ""


# -- Rows ---------------------------------------------------------------------

## A feed may mix feeds and books, so every row has the book row's shape.
func _bind_mixed_row(row: Control, index: int) -> void:
	if index < 0 or index >= _rows.size():
		return
	var item: Dictionary = _rows[index]
	var cover := row.get_node("Cover") as TextureRect
	cover.visible = str(item.kind) == "book" or _rows_have_books or _rows_have_covers
	if str(item.kind) == "book":
		_bind_book(row, item)
		return
	var state := row.get_node("State") as Button
	_disconnect_all(state.pressed)
	state.text = ""
	state.tooltip_text = ""
	state.disabled = true
	state.flat = true
	# Kept, empty, beside books so the titles line up, and gone where there are none.
	state.visible = _rows_have_books
	state.get_node("Pct").visible = false
	(row.get_node("Main") as MarqueeButton).tooltip_text = ""
	_bind_nav_row(row, index)
