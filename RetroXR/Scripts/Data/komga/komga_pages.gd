## A comic or PDF streamed off Komga through OPDS-PSE. Its path
## `komga://book/<id>?pages=<n>&stream=<template>` holds the stream relative to the
## server's URL, so a saved room reopens the book even after the address changes.
class_name KomgaPages
extends OpdsPages


const SCHEME := "komga://book/"
## Komga converts any page to JPEG on request.
const STREAM_FALLBACK := "/opds/v1.2/books/%s/pages/{pageNumber}?convert=jpeg"

var config := KomgaConfig.new()
var book_id := ""
static var _rest_failed_logged := false


static func is_remote(path: String) -> bool:
	return path.begins_with(SCHEME)


static func path_for(id: String, pages: int, stream: String) -> String:
	return "%s%s?pages=%d&stream=%s" % [SCHEME, id.uri_encode(), pages, stream.uri_encode()]


static func parse_path(path: String) -> Dictionary:
	if not is_remote(path):
		return {}
	var rest := path.trim_prefix(SCHEME)
	var out := {"id": rest.get_slice("?", 0).uri_decode(), "pages": 0, "stream": ""}
	var query := rest.substr(rest.find("?") + 1) if rest.contains("?") else ""
	for pair: String in query.split("&", false):
		var name := pair.get_slice("=", 0)
		var value := pair.substr(name.length() + 1).uri_decode()
		if name == "pages":
			out.pages = value.to_int()
		elif name == "stream":
			out.stream = value
	return out


## Rebuilds a netplay peer's path so it names only a page stream on this device's server.
## Any other template is replaced, so a peer cannot choose a URL for this device to fetch.
static func sanitize(path: String) -> String:
	var parsed := parse_path(path)
	if parsed.is_empty():
		return ""
	var id := str(parsed.id)
	if id.is_empty() or not RegEx.create_from_string("^[A-Za-z0-9_-]{1,64}$").search(id):
		return ""
	var pages := int(parsed.pages)
	if pages <= 0:
		return ""
	var stream := str(parsed.stream)
	var own := RegEx.create_from_string("^/opds/v1[.]2/books/%s/pages/[{]pageNumber[}](\\?convert=(jpeg|png))?$" % id)
	if own.search(stream) == null:
		stream = STREAM_FALLBACK % id
	return path_for(id, pages, stream)


func server_name() -> String:
	return "Komga"


func describe_error(res: Dictionary) -> String:
	return KomgaServer.describe_page_error(res, config)


func open(host: Node, path: String) -> String:
	var parsed := parse_path(path)
	config.load_config()
	if parsed.is_empty() or str(parsed.stream).is_empty():
		return "Not a Komga book"
	book_id = str(parsed.id)
	if not config.is_configured():
		print("[Komga] book %s: Komga is not set up on this device (enabled=%s, server=%s)" % [book_id,
			config.enabled, "set" if not config.base_url.is_empty() else "none"])
		return not_set_up_message()
	var pages := int(parsed.pages)
	var seeded := take_seed(path, BookServerProgress.written_msec("Komga", "book " + book_id))
	if seeded != NO_SEED:
		server_progress = seeded
		print("[Komga] book %s: read progress from the feed's pse:lastRead, %s" % [book_id,
			_describe(seeded, pages)])
	else:
		var book := await _rest_book(host)
		if book.ok and book.data is Dictionary:
			pages = _adopt_rest_book(book.data as Dictionary, pages)
	var stream := str(parsed.stream)
	var template := stream if stream.contains("://") else config.base_url + stream
	print("[Komga] opening book %s by its page stream (%d pages)" % [book_id, pages])
	var why := await open_stream(host, KomgaServer.client_for(config), template, pages)
	# The stream decides whether the book exists. Behind a proxy that passes only
	# /opds/, the REST API answers 404 for every book.
	if open_code == 404:
		print("[Komga] book %s: not on this server (its first page answered HTTP 404)" % book_id)
		return not_found_message()
	if not why.is_empty():
		return why
	_make_progress()
	return ""


func _rest_book(host: Node) -> Dictionary:
	var res: Dictionary = await BookServerHttp.send(host, config.base_url + "/api/v1/books/" + book_id.uri_encode(),
		config.auth_headers())
	if int(res.code) == 404 or int(res.code) == 403:
		print("[Komga] book %s: the REST API answered HTTP %d; its page stream decides whether it opens"
			% [book_id, int(res.code)])
	elif not res.ok and not _rest_failed_logged:
		_rest_failed_logged = true
		print("[Komga] no book details from the REST API (%s); books open without read progress"
			% BookServerProgress.failure_text(res))
	return res


## Komga counts pages from 1 and sets `completed` after the last page. The server's
## page count wins over the path's because the file may have been replaced.
func _adopt_rest_book(book: Dictionary, pages: int) -> int:
	var media: Variant = book.get("media", {})
	var count := int((media as Dictionary).get("pagesCount", 0)) if media is Dictionary else 0
	if count > 0 and count != pages:
		print("[Komga] book %s: the server lists %d pages where the path says %d; streaming %d" % [book_id,
			count, pages, count])
		pages = count
	var read: Variant = book.get("readProgress", null)
	if read is Dictionary:
		var done := bool((read as Dictionary).get("completed", false))
		server_progress = pages if done else OpdsPages.last_read_value(int((read as Dictionary).get("page", 0)), pages)
	print("[Komga] book %s: read progress from the REST API, %s" % [book_id, _describe(server_progress, pages)])
	return pages


func _make_progress() -> void:
	var cfg := config
	var url := config.base_url + "/api/v1/books/" + book_id.uri_encode() + "/read-progress"
	var pages := page_total
	var write := func(value: int) -> Dictionary:
		var body := {"completed": true} if value >= pages else {"page": maxi(value, 0) + 1}
		var at := _write_host()
		if at == null:
			return {"ok": false, "code": 0, "error": "no scene tree"}
		return await BookServerHttp.send(at, url, cfg.auth_headers(), HTTPClient.METHOD_PATCH, body)
	progress = BookServerProgress.new(write, "Komga", "book " + book_id, page_total, server_progress)


static func _describe(value: int, pages: int) -> String:
	if value == BookServerProgress.NONE:
		return "none"
	if value >= pages:
		return "read to the end"
	return "page %d of %d" % [value + 1, pages]
