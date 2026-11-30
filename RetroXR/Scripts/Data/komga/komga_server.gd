## The Komga-specific parts on top of the plain OPDS client. It signs requests,
## explains Komga's 401 and 403 replies, reads reading direction and series covers
## from the REST API because OPDS 1.2 carries neither, and fixes links Komga writes.
class_name KomgaServer
extends RefCounted


const TAG := "Komga"
const READING_RTL := "RIGHT_TO_LEFT"

static var _directions: Dictionary = {}
static var _direction_failed_logged := false


static func client_for(cfg: KomgaConfig) -> OpdsClient:
	var client := OpdsClient.create(cfg.catalog_url(), cfg.auth_headers(), TAG)
	client.rewrite = func(url: String) -> String: return rebase(cfg, url)
	return client


## Moves a Komga link that names another host onto the configured server. Komga
## writes such links behind a reverse proxy that does not pass the Host header on.
static func rebase(cfg: KomgaConfig, url: String) -> String:
	var own := OpdsFeed.origin_of(cfg.base_url)
	var theirs := OpdsFeed.origin_of(url)
	if own.is_empty() or theirs.is_empty() or theirs == own:
		return url
	var base_path := cfg.base_url.substr(own.length())
	var rest := url.substr(url.find("://") + 3)
	var slash := rest.find("/")
	if slash < 0:
		return url
	var path_and_query := rest.substr(slash)
	for marker: String in ["/opds/", "/api/"]:
		if path_and_query.begins_with(base_path + marker):
			return own + path_and_query
	return url


static func test_connection(host: Node, cfg: KomgaConfig) -> Dictionary:
	if cfg.base_url.is_empty():
		return {"ok": false, "summary": "Enter a server URL"}
	if cfg.auth_headers().is_empty():
		return {"ok": false, "summary": "Enter an API key, or a username and password"}
	var client := client_for(cfg)
	var res: Dictionary = await client.fetch_feed(host)
	if not res.ok:
		return {"ok": false, "summary": "Komga: " + describe_error(res, cfg)}
	var catalog: OpdsFeed = res.feed
	var libraries := libraries_href(catalog)
	if libraries.is_empty():
		return {"ok": true, "summary": "Komga connected"}
	var libs: Dictionary = await client.fetch_feed(host, libraries)
	if not libs.ok:
		return {"ok": true, "summary": "Komga connected"}
	var count := (libs.feed as OpdsFeed).entries.size()
	return {"ok": true, "summary": "Komga connected: %d librar%s" % [count, "y" if count == 1 else "ies"]}


static func libraries_href(catalog: OpdsFeed) -> String:
	for entry: Dictionary in catalog.entries:
		var href := OpdsFeed.navigation_href(entry)
		if OpdsFeed.path_of(href).ends_with("/libraries"):
			return href
	return ""


static func describe_error(res: Dictionary, cfg: KomgaConfig) -> String:
	var code := int(res.get("code", 0))
	if code == 401:
		if cfg.auth_mode == KomgaConfig.AUTH_BASIC:
			return "the username or password was refused (HTTP 401)"
		return "the API key was refused (HTTP 401). API keys need Komga 1.20 or later"
	if code == 403:
		return "the account is missing a permission (HTTP 403)"
	if code >= 300 and code < 400:
		return "the server redirected (HTTP %d); check the URL and its scheme" % code
	return str(res.get("error", "no reply"))


static func describe_page_error(res: Dictionary, cfg: KomgaConfig) -> String:
	if int(res.get("code", 0)) == 403:
		return "the account needs the Page streaming role"
	return describe_error(res, cfg)


static func describe_download_error(res: Dictionary, cfg: KomgaConfig) -> String:
	if int(res.get("code", 0)) == 403:
		return "the account needs the File download role"
	return describe_error(res, cfg)


## Komga sets the entry id to the book id. A urn id falls back to the acquisition link.
static func book_id_of(entry: Dictionary) -> String:
	var id := str(entry.get("id", "")).strip_edges()
	if not id.is_empty() and not id.contains(":") and not id.contains("/"):
		return id
	var href := str(OpdsFeed.acquisition(entry).get("href", OpdsFeed.stream(entry).get("href", "")))
	var m := RegEx.create_from_string("/books/([^/?#]+)/").search(href)
	return m.get_string(1) if m != null else ""


static func series_cover(cfg: KomgaConfig, feed_url: String) -> String:
	var m := RegEx.create_from_string("/opds/v1[.]2/series/([^/?#]+)$").search(OpdsFeed.path_of(feed_url))
	if m == null:
		return ""
	return cfg.base_url + "/api/v1/series/" + m.get_string(1) + "/thumbnail"


## Komga serves GIF pages unconverted and Godot cannot decode GIF, so a GIF stream asks for PNG.
static func stream_template(stream: Dictionary) -> String:
	var href := str(stream.get("href", ""))
	if str(stream.get("type", "")).to_lower() != "image/gif" or href.contains("convert="):
		return href
	return href + ("&" if href.contains("?") else "?") + "convert=png"


## A relative URL keeps a saved book working after the server's address changes.
static func relative_to_base(cfg: KomgaConfig, url: String) -> String:
	var at := rebase(cfg, url)
	return at.substr(cfg.base_url.length()) if at.begins_with(cfg.base_url + "/") else at


## Any failure to read the series' direction reads left to right and is logged once.
static func right_to_left(host: Node, cfg: KomgaConfig, book_id: String) -> bool:
	if book_id.is_empty():
		return false
	var key := "%s|%s" % [cfg.identity().md5_text(), book_id]
	if _directions.has(key):
		return bool(_directions[key])
	var book: Dictionary = await BookServerHttp.send(host, cfg.base_url + "/api/v1/books/" + book_id.uri_encode(),
		cfg.auth_headers())
	var series_id := str((book.data as Dictionary).get("seriesId", "")) if book.ok and book.data is Dictionary else ""
	if series_id.is_empty():
		_log_direction_failure(book)
		return false
	var series: Dictionary = await BookServerHttp.send(host,
		cfg.base_url + "/api/v1/series/" + series_id.uri_encode(), cfg.auth_headers())
	if not series.ok or not (series.data is Dictionary):
		_log_direction_failure(series)
		return false
	var metadata: Variant = (series.data as Dictionary).get("metadata", {})
	var direction := str((metadata as Dictionary).get("readingDirection", "")) if metadata is Dictionary else ""
	var rtl := direction == READING_RTL
	_directions[key] = rtl
	print("[Komga] series %s reads %s" % [series_id, direction if not direction.is_empty() else "with no direction set"])
	return rtl


static func _log_direction_failure(res: Dictionary) -> void:
	if _direction_failed_logged:
		return
	_direction_failed_logged = true
	print("[Komga] no reading direction from the REST API (HTTP %d, %s); books read left to right"
		% [int(res.get("code", 0)), str(res.get("error", ""))])
