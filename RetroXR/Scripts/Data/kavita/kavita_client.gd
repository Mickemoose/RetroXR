## KavitaClient — the one place that talks to a Kavita server.
##
## Every call sends the Auth Key as `x-api-key` (Kavita 0.8.9's way for a client).
## A server that refuses that header (an older Kavita, whose per-user API key is
## only exchanged for a JWT) gets one exchange through /api/Plugin/authenticate,
## and the token it returns is used from then on for that server and key.
##
## Redirects are never followed: a redirect to another host would carry the key
## with it.
class_name KavitaClient
extends RefCounted


const PLUGIN_NAME := "RetroXR"

## A JWT from /api/Plugin/authenticate, and the server + key it was issued for.
static var _bearer := ""
static var _bearer_for := ""


## {ok, code, error, data} for a JSON endpoint. `host` parents the HTTPRequest.
## `quiet` leaves a failure unlogged for a caller that logs its own, such as a progress write.
static func request_json(host: Node, cfg: KavitaConfig, endpoint: String,
		method: int = HTTPClient.METHOD_GET, body: Variant = null, quiet := false) -> Dictionary:
	return await _send(host, cfg, endpoint, method, body, "", 30.0, Callable(), quiet)


## Download `endpoint` into `path` (via a .part file). {ok, code, error}.
## `on_progress(received: int, total: int)` is called once a frame while the body
## arrives; total is -1 when the server does not say.
static func download(host: Node, cfg: KavitaConfig, endpoint: String, path: String,
		on_progress: Callable = Callable()) -> Dictionary:
	var part := path + ".part"
	var res: Dictionary = await _send(host, cfg, endpoint, HTTPClient.METHOD_GET, null, part, 0.0, on_progress)
	return BookServerHttp.move_into_place(res, part, path, "Kavita")


## A comic of any archive Kavita reads (CBR, CB7, CBT, CBZ) saved as a CBZ at
## `path`. Kavita serves each page as an image through /api/Reader/image, so a
## RAR or 7z never has to be opened here; the pages go into a plain ZIP the book
## reader already opens. `pages` is the chapter's page count (0: asked first).
## `on_progress(done: int, total: int)` after each page. {ok, code, error}.
static func fetch_comic_as_cbz(host: Node, cfg: KavitaConfig, chapter_id: int, pages: int,
		path: String, on_progress: Callable = Callable()) -> Dictionary:
	if pages <= 0:
		var info: Dictionary = await request_json(host, cfg, "/api/Reader/chapter-info?chapterId=%d" % chapter_id)
		if info.ok and info.data is Dictionary:
			pages = int((info.data as Dictionary).get("pages", 0))
	if pages <= 0:
		return {"ok": false, "code": 0, "error": "Kavita gave no page count", "data": null}
	var fetch := func(page: int, to_path: String) -> Dictionary:
		# apiKey in the query as well as the header: Kavita's image endpoints read it there.
		return await _send(host, cfg, "/api/Reader/image?chapterId=%d&page=%d&extractPdf=false&apiKey=%s"
			% [chapter_id, page, cfg.auth_key.uri_encode()], HTTPClient.METHOD_GET, null, to_path, 60.0)
	return await BookServerHttp.pages_to_cbz(fetch, pages, path, on_progress, "Kavita", "chapter %d" % chapter_id)


## "png", "jpg" or "webp" from an image's first bytes, "" for anything else.
static func image_extension(bytes: PackedByteArray) -> String:
	return BookServerHttp.image_extension(bytes)


## Ask the server whether this key works: its libraries, so a pass also says what
## the key can see. {ok: bool, summary: String}.
static func test_connection(host: Node, cfg: KavitaConfig) -> Dictionary:
	if cfg.base_url.is_empty() or cfg.auth_key.is_empty():
		return {"ok": false, "summary": "Enter a server URL and an Auth Key"}
	var res: Dictionary = await request_json(host, cfg, "/api/Library/libraries")
	if not res.ok:
		return {"ok": false, "summary": "Kavita: " + describe_error(res)}
	var count: int = (res.data as Array).size() if res.data is Array else 0
	return {"ok": true, "summary": "Kavita connected: %d librar%s" % [count, "y" if count == 1 else "ies"]}


## What to tell the player about a failed reply.
static func describe_error(res: Dictionary) -> String:
	var code := int(res.get("code", 0))
	if code == 401 or code == 403:
		return "the Auth Key was refused (HTTP %d)" % code
	if code >= 300 and code < 400:
		return "the server redirected (HTTP %d); check the URL and its scheme" % code
	return str(res.get("error", "no reply"))


static func _identity(cfg: KavitaConfig) -> String:
	return cfg.base_url + "\n" + cfg.auth_key


static func _headers(cfg: KavitaConfig) -> PackedStringArray:
	if not _bearer.is_empty() and _bearer_for == _identity(cfg):
		return PackedStringArray(["Authorization: Bearer " + _bearer])
	return cfg.auth_headers()


static func _send(host: Node, cfg: KavitaConfig, endpoint: String, method: int,
		body: Variant, download_to: String, timeout: float,
		on_progress: Callable = Callable(), quiet := false) -> Dictionary:
	if cfg.base_url.is_empty() or cfg.auth_key.is_empty():
		return {"ok": false, "code": 0, "error": "Kavita is not set up", "data": null}
	var res := await _raw(host, cfg.base_url + endpoint, _headers(cfg), method, body, download_to, timeout, on_progress)
	# Refused the header and no token tried yet: the older exchange, then once more.
	if int(res.code) == 401 and _bearer_for != _identity(cfg):
		print("[Kavita] %s refused x-api-key (401); trying /api/Plugin/authenticate" % endpoint)
		if await _exchange_key(host, cfg):
			res = await _raw(host, cfg.base_url + endpoint, _headers(cfg), method, body, download_to, timeout, on_progress)
	if not res.ok and not quiet:
		push_warning("[Kavita] %s %s failed: %s (HTTP %d)" % [
			"POST" if method == HTTPClient.METHOD_POST else "GET", endpoint, res.error, int(res.code)])
	return res


## The pre-0.8.9 way: the key for a JWT. Remembers a refusal too, so a bad key
## is not exchanged again on every call.
static func _exchange_key(host: Node, cfg: KavitaConfig) -> bool:
	_bearer = ""
	_bearer_for = _identity(cfg)
	var url := "%s/api/Plugin/authenticate?apiKey=%s&pluginName=%s" % [
		cfg.base_url, cfg.auth_key.uri_encode(), PLUGIN_NAME]
	var res := await _raw(host, url, PackedStringArray(), HTTPClient.METHOD_POST, null, "", 30.0)
	if res.ok and res.data is Dictionary:
		_bearer = str((res.data as Dictionary).get("token", ""))
	print("[Kavita] key exchange %s (HTTP %d)" % ["gave a token" if not _bearer.is_empty() else "failed", int(res.code)])
	return not _bearer.is_empty()


static func _raw(host: Node, url: String, headers: PackedStringArray, method: int,
		body: Variant, download_to: String, timeout: float,
		on_progress: Callable = Callable()) -> Dictionary:
	return await BookServerHttp.send(host, url, headers, method, body, download_to, timeout, on_progress)
