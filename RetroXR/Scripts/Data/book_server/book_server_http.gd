## HTTP for every book server client. Each request is an HTTPRequest under the node
## that asked, so it dies with its menu. Redirects are never followed, because a
## redirect to another host would carry the player's credentials along.
class_name BookServerHttp
extends RefCounted


const JSON_TYPE := "application/json"


## Returns {ok, code, error, data, headers}. `data` is parsed JSON, the raw bytes
## for any other `accept`, or null when the body went to `download_to`.
static func send(host: Node, url: String, headers: PackedStringArray,
		method: int = HTTPClient.METHOD_GET, body: Variant = null, download_to := "",
		timeout := 30.0, on_progress := Callable(), accept := JSON_TYPE) -> Dictionary:
	if not is_instance_valid(host) or not host.is_inside_tree():
		return {"ok": false, "code": 0, "error": "menu closed", "data": null, "headers": PackedStringArray()}
	var req := HTTPRequest.new()
	req.use_threads = true
	req.max_redirects = 0
	req.timeout = timeout
	if not download_to.is_empty():
		req.download_file = download_to
	host.add_child(req)
	var all := PackedStringArray(headers)
	if download_to.is_empty() and not accept.is_empty():
		all.append("Accept: " + accept)
	var payload := ""
	if body != null:
		all.append("Content-Type: application/json")
		payload = JSON.stringify(body)
	var err := req.request(url, all, method, payload)
	if err != OK:
		req.queue_free()
		return {"ok": false, "code": 0, "error": "request failed (%s)" % error_string(err), "data": null,
			"headers": PackedStringArray()}
	var result: Array = []
	if on_progress.is_valid():
		var box := {"done": false, "result": []}
		req.request_completed.connect(func(r: int, c: int, h: PackedStringArray, b: PackedByteArray) -> void:
			box.result = [r, c, h, b]
			box.done = true, CONNECT_ONE_SHOT)
		while not box.done and is_instance_valid(req) and req.is_inside_tree():
			on_progress.call(req.get_downloaded_bytes(), req.get_body_size())
			await req.get_tree().process_frame
		if not box.done:
			return {"ok": false, "code": 0, "error": "menu closed", "data": null, "headers": PackedStringArray()}
		result = box.result
	else:
		result = await req.request_completed
	req.queue_free()
	var code := int(result[1])
	var reply_headers := result[2] as PackedStringArray
	if int(result[0]) != HTTPRequest.RESULT_SUCCESS:
		return {"ok": false, "code": code, "error": "no reply (result %d)" % int(result[0]), "data": null,
			"headers": reply_headers}
	if code < 200 or code >= 300:
		return {"ok": false, "code": code, "error": "HTTP %d" % code, "data": null, "headers": reply_headers}
	var data: Variant = null
	if download_to.is_empty():
		var bytes := result[3] as PackedByteArray
		data = JSON.parse_string(bytes.get_string_from_utf8()) if accept.begins_with(JSON_TYPE) else bytes
	return {"ok": true, "code": code, "error": "", "data": data, "headers": reply_headers}


## The .part file keeps a book that stops halfway from passing for a whole one.
static func download(host: Node, url: String, headers: PackedStringArray, path: String,
		on_progress := Callable(), tag := "BookServer") -> Dictionary:
	var part := path + ".part"
	var res: Dictionary = await send(host, url, headers, HTTPClient.METHOD_GET, null, part, 0.0, on_progress)
	return move_into_place(res, part, path, tag)


static func move_into_place(res: Dictionary, part: String, path: String, tag := "BookServer") -> Dictionary:
	if not res.ok:
		DirAccess.remove_absolute(part)
		return res
	if DirAccess.rename_absolute(part, path) != OK:
		DirAccess.remove_absolute(part)
		push_warning("[%s] could not move %s into place" % [tag, part])
		return {"ok": false, "code": 0, "error": "could not save the file", "data": null}
	return res


## Builds a CBZ from page images for an archive the reader cannot open (CBR, CB7, CBT).
## One failed page fails the whole book and leaves no file behind.
static func pages_to_cbz(fetch_page: Callable, pages: int, path: String,
		on_progress := Callable(), tag := "BookServer", what := "book") -> Dictionary:
	if pages <= 0:
		return {"ok": false, "code": 0, "error": "the server gave no page count", "data": null}
	var part := path + ".part"
	var page_tmp := path + ".page"
	var zip := ZIPPacker.new()
	if zip.open(part) != OK:
		return {"ok": false, "code": 0, "error": "could not write the file", "data": null}
	print("[%s] %s: fetching %d pages into a CBZ" % [tag, what, pages])
	var res: Dictionary = {"ok": true, "code": 200, "error": "", "data": null}
	for page in pages:
		res = await fetch_page.call(page, page_tmp)
		if not res.ok:
			break
		var bytes := FileAccess.get_file_as_bytes(page_tmp)
		var ext := image_extension(bytes)
		if ext.is_empty():
			res = {"ok": false, "code": 0, "error": "page %d is not an image" % (page + 1), "data": null}
			break
		zip.start_file("%04d.%s" % [page + 1, ext])
		zip.write_file(bytes)
		zip.close_file()
		if on_progress.is_valid():
			on_progress.call(page + 1, pages)
	zip.close()
	DirAccess.remove_absolute(page_tmp)
	if not res.ok:
		DirAccess.remove_absolute(part)
		print("[%s] %s: no CBZ made: %s" % [tag, what, str(res.get("error", ""))])
		return res
	if DirAccess.rename_absolute(part, path) != OK:
		DirAccess.remove_absolute(part)
		return {"ok": false, "code": 0, "error": "could not save the file", "data": null}
	print("[%s] %s saved as %s" % [tag, what, path])
	return res


## A server's file name may not match its format, so an image is known by its bytes.
static func image_extension(bytes: PackedByteArray) -> String:
	if bytes.size() < 12:
		return ""
	if bytes[0] == 0x89 and bytes[1] == 0x50:
		return "png"
	if bytes[0] == 0xFF and bytes[1] == 0xD8:
		return "jpg"
	if bytes.slice(0, 4).get_string_from_ascii() == "RIFF" and bytes.slice(8, 12).get_string_from_ascii() == "WEBP":
		return "webp"
	return ""


static func decode_image(bytes: PackedByteArray) -> Image:
	var img := Image.new()
	var err := ERR_FILE_UNRECOGNIZED
	match image_extension(bytes):
		"png": err = img.load_png_from_buffer(bytes)
		"jpg": err = img.load_jpg_from_buffer(bytes)
		"webp": err = img.load_webp_from_buffer(bytes)
	return img if err == OK and not img.is_empty() else null
