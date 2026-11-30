## KavitaPages: a comic or PDF read straight off a Kavita server, page by page,
## with nothing downloaded first. A PDFBook whose path is
## `kavita://chapter/<id>[?file=<name>]` opens one of these instead of a file.
##
## Kavita renders every page of any archive (CBR, CB7, CBZ) and of a PDF as an
## image through /api/Reader/image, and says each page's size through
## /api/Reader/file-dimensions, so the book knows its shape before the first page
## arrives. EPUBs are not streamed: Kavita's book reader serves HTML, not pages.
##
## A fetched page lands in the book's own page cache like any rendered one, so a
## page read once opens from disk after that.
##
## Kavita's chapter ids count up from 1 on every server, so the path also carries the
## file's name and a chapter whose file differs is refused. Kavita counts progress
## pages from 0 and marks a chapter read when the page sent equals its page count.
class_name KavitaPages
extends BookServerPages


const SCHEME := "kavita://chapter/"

var config := KavitaConfig.new()
var chapter_id := 0
## A PDF on the server: its pages are asked for as images (extractPdf).
var is_pdf := false


static func is_remote(path: String) -> bool:
	return path.begins_with(SCHEME)


## `file` is a bare name with no folders.
static func path_for(chapter: int, file := "") -> String:
	var path := SCHEME + str(chapter)
	return path + "?file=" + file.get_file().uri_encode() if not file.is_empty() else path


static func chapter_of(path: String) -> int:
	return path.trim_prefix(SCHEME).get_slice("/", 0).get_slice("?", 0).to_int() if is_remote(path) else 0


## The file name a path carries, or "" for a path from before it carried one.
static func file_of(path: String) -> String:
	if not is_remote(path) or not path.contains("?"):
		return ""
	for pair: String in path.substr(path.find("?") + 1).split("&", false):
		if pair.get_slice("=", 0) == "file":
			return pair.substr(5).uri_decode().get_file()
	return ""


## Every path a netplay peer supplies goes through this, so nothing else it carried is used.
static func sanitize(path: String) -> String:
	var chapter := chapter_of(path)
	return path_for(chapter, file_of(path)) if chapter > 0 else ""


## Learn the chapter's page count, shape and read progress. "" when it opened, else why not.
func open(host: Node, path: String) -> String:
	chapter_id = chapter_of(path)
	config.load_config()
	if chapter_id <= 0:
		return "Not a Kavita book"
	if not config.is_configured():
		print("[Kavita] chapter %d: Kavita is not set up on this device (enabled=%s, server=%s)" % [chapter_id,
			config.enabled, "set" if not config.base_url.is_empty() else "none"])
		return not_set_up_message()
	var info: Dictionary = await KavitaClient.request_json(host, config,
		"/api/Reader/chapter-info?chapterId=%d" % chapter_id)
	# Kavita answers a chapter it does not have with 204 and no body, or 400.
	if (info.ok and not (info.data is Dictionary)) or int(info.code) in [400, 404]:
		print("[Kavita] chapter %d: not on this server (HTTP %d)" % [chapter_id, int(info.code)])
		return not_found_message()
	if not info.ok:
		return "Kavita: " + KavitaClient.describe_error(info)
	var data: Dictionary = info.data
	var want_file := file_of(path)
	var have_file := str(data.get("fileName", "")).get_file()
	if not want_file.is_empty() and not have_file.is_empty() and want_file != have_file:
		print("[Kavita] chapter %d: the path names %s but this server's chapter %d is %s; not opened"
			% [chapter_id, want_file, chapter_id, have_file])
		return "Chapter %d on your Kavita server is a different book." % chapter_id
	page_total = int(data.get("pages", 0))
	is_pdf = have_file.get_extension().to_lower() == "pdf"
	if page_total <= 0:
		return "Kavita lists no pages"
	var dims: Dictionary = await KavitaClient.request_json(host, config,
		"/api/Reader/file-dimensions?chapterId=%d&extractPdf=%s" % [chapter_id, "true" if is_pdf else "false"])
	if dims.ok and dims.data is Array and not (dims.data as Array).is_empty():
		var first: Dictionary = (dims.data as Array)[0]
		var w := int(first.get("width", 0))
		var h := int(first.get("height", 0))
		if w > 0 and h > 0:
			page_size = Vector2i(w, h)
	await _read_progress(host, data)
	print("[Kavita] streaming chapter %d: %d pages, %dx%d%s, %s" % [chapter_id, page_total,
		page_size.x, page_size.y, ", a PDF" if is_pdf else "", progress.describe(server_progress)])
	return ""


## A failure reads as no progress, and the book opens all the same.
func _read_progress(host: Node, info: Dictionary) -> void:
	var got: Dictionary = await KavitaClient.request_json(host, config,
		"/api/Reader/get-progress?chapterId=%d" % chapter_id)
	if got.ok and got.data is Dictionary:
		server_progress = progress_value((got.data as Dictionary).get("pageNum", 0), page_total)
	else:
		print("[Kavita] chapter %d: no read progress from the server (%s); the book opens without it"
			% [chapter_id, BookServerProgress.failure_text(got)])
	# Captured by value, so the write still works after this source is gone.
	var cfg := config
	var pages := page_total
	var body := {
		"chapterId": chapter_id,
		"volumeId": int(info.get("volumeId", 0)),
		"seriesId": int(info.get("seriesId", 0)),
		"libraryId": int(info.get("libraryId", 0)),
		"pageNum": 0,
	}
	var write := func(value: int) -> Dictionary:
		var sent := body.duplicate()
		sent["pageNum"] = clampi(value, 0, pages)
		var at := _write_host()
		if at == null:
			return {"ok": false, "code": 0, "error": "no scene tree"}
		return await KavitaClient.request_json(at, cfg, "/api/Reader/progress", HTTPClient.METHOD_POST, sent, true)
	progress = BookServerProgress.new(write, "Kavita", "chapter %d" % chapter_id, page_total, server_progress)


## Kavita's pageNum 0 is the cover, and the page count or more is read to the end.
static func progress_value(page_num: Variant, pages: int) -> int:
	var n := int(page_num)
	if n <= 0:
		return BookServerProgress.NONE
	return mini(n, pages) if pages > 0 else n


func server_name() -> String:
	return "Kavita"


func describe_error(res: Dictionary) -> String:
	return KavitaClient.describe_error(res)


func _fetch(host: Node, page: int, to_path: String) -> Dictionary:
	# apiKey in the query as well as the header: Kavita's image endpoints read it there.
	return await KavitaClient.download(host, config,
		"/api/Reader/image?chapterId=%d&page=%d&extractPdf=%s&apiKey=%s" % [chapter_id, page,
		"true" if is_pdf else "false", config.auth_key.uri_encode()], to_path)


## A page's bytes as an image, on any thread. Null when they are not one.
static func decode(bytes: PackedByteArray) -> Image:
	return decode_image(bytes)
