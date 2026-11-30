## A book streamed one page image per request through an OPDS-PSE stream link.
## PSE gives no page size, so the first page is fetched while the book opens and
## is kept on disk until the book asks for it.
class_name OpdsPages
extends BookServerPages


const TMP_DIR := "user://opds_pages"
## How long the `pse:lastRead` a feed listed stands in for the server's record.
## After that, or once this device has written the book's progress, the server is asked.
const SEED_SECONDS := 120.0
const NO_SEED := -2

## path -> {value, listed msec}, left by the browser for the book's page source.
static var _seeds := {}

var client: OpdsClient
var template := ""
var max_width := 2048
## The first page's HTTP status. A server layer reads 404 as the book being gone.
var open_code := 0
var _first_page := ""


func server_name() -> String:
	return "the OPDS server"


## Returns "" when the stream opened, else the reason.
func open_stream(host: Node, opds: OpdsClient, stream_template: String, count: int) -> String:
	client = opds
	template = stream_template
	page_total = count
	if not template.contains("{pageNumber}"):
		return "The book has no page stream"
	if page_total <= 0:
		return "The server lists no pages"
	DirAccess.make_dir_recursive_absolute(TMP_DIR)
	# Its own name, as the same book may be opening twice at once.
	var first := TMP_DIR.path_join("%s-%d.first" % [template.md5_text().left(12), randi()])
	var res: Dictionary = await client.fetch_page(host, template, 0, first, max_width)
	open_code = int(res.get("code", 0))
	if not res.ok:
		return describe_error(res)
	var size := image_size(FileAccess.get_file_as_bytes(first))
	if size.x <= 0 or size.y <= 0:
		DirAccess.remove_absolute(first)
		print("[%s] the first page of a stream is not an image this reader knows" % client.tag)
		return "The first page is not a picture RetroXR can show"
	page_size = size
	_first_page = first
	print("[%s] streaming %d pages, %dx%d" % [client.tag, page_total, page_size.x, page_size.y])
	return ""


func _fetch(host: Node, page: int, to_path: String) -> Dictionary:
	if page == 0 and not _first_page.is_empty() and FileAccess.file_exists(_first_page):
		var kept := _first_page
		_first_page = ""
		if DirAccess.rename_absolute(kept, to_path) == OK:
			return {"ok": true, "code": 200, "error": "", "data": null}
	return await client.fetch_page(host, template, page, to_path, max_width)


func close() -> void:
	super()
	if not _first_page.is_empty():
		DirAccess.remove_absolute(_first_page)
		_first_page = ""


## `last_read` is `pse:lastRead`, which counts pages from 1, or -1 when the feed gave none.
static func seed_last_read(path: String, last_read: int, count: int, listed_msec: int) -> void:
	_seeds[path] = {"value": last_read_value(last_read, count), "listed": listed_msec}


static func take_seed(path: String, written_msec := 0) -> int:
	var seed: Dictionary = _seeds.get(path, {})
	_seeds.erase(path)
	if seed.is_empty():
		return NO_SEED
	var listed := int(seed.listed)
	if Time.get_ticks_msec() - listed > int(SEED_SECONDS * 1000.0) or written_msec >= listed:
		return NO_SEED
	return int(seed.value)


## Page 1 is the cover and counts as no progress.
static func last_read_value(last_read: int, count: int) -> int:
	if last_read <= 1:
		return BookServerProgress.NONE
	if count > 0 and last_read >= count:
		return count
	return last_read - 1
