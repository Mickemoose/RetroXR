## Reads an OPDS 1.2 catalog over HTTP for a server layer such as KomgaServer.
## Credentials are sent only to the catalog's own origin. Log lines go through
## `redact` because some servers put the key in the URL path.
class_name OpdsClient
extends RefCounted


const ACCEPT_FEED := "application/atom+xml;profile=opds-catalog, application/atom+xml;q=0.9, application/xml;q=0.8, */*;q=0.5"
const ACCEPT_OPENSEARCH := "application/opensearchdescription+xml, application/xml;q=0.9, */*;q=0.5"
const ACCEPT_IMAGE := "image/jpeg, image/png, image/webp;q=0.9"

var catalog_url := ""
var auth_headers := PackedStringArray()
var tag := "OPDS"
## Maps every URL before it is fetched, so a server layer can fix links that name the wrong host.
var rewrite := Callable()
var _warned_hosts := {}


static func create(catalog: String, headers: PackedStringArray, log_tag := "OPDS") -> OpdsClient:
	var c := OpdsClient.new()
	c.catalog_url = catalog
	c.auth_headers = headers
	c.tag = log_tag
	return c


func headers_for(url: String) -> PackedStringArray:
	var own := OpdsFeed.origin_of(catalog_url)
	if not own.is_empty() and OpdsFeed.origin_of(url) == own:
		return auth_headers
	var other := OpdsFeed.origin_of(url)
	if not auth_headers.is_empty() and not _warned_hosts.has(other):
		_warned_hosts[other] = true
		print("[%s] %s is not the catalog's server; requests there are not signed" % [tag, other])
	return PackedStringArray()


## Returns {ok, code, error, feed}. A reply that is not an Atom feed, such as a login page, fails.
func fetch_feed(host: Node, url := "") -> Dictionary:
	var at := _prepare(catalog_url if url.is_empty() else url)
	var res: Dictionary = await BookServerHttp.send(host, at, headers_for(at), HTTPClient.METHOD_GET,
		null, "", 30.0, Callable(), ACCEPT_FEED)
	if not res.ok:
		push_warning("[%s] feed %s failed: %s (HTTP %d)" % [tag, redact(at), res.error, int(res.code)])
		return {"ok": false, "code": res.code, "error": res.error, "feed": null}
	var feed := OpdsFeed.parse(res.data as PackedByteArray, at)
	if feed == null:
		push_warning("[%s] %s did not answer with an OPDS feed (%d bytes)" % [tag, redact(at),
			(res.data as PackedByteArray).size()])
		return {"ok": false, "code": res.code, "error": "the server did not answer with an OPDS feed", "feed": null}
	print("[%s] feed '%s': %d entries%s" % [tag, feed.title, feed.entries.size(),
		", more pages follow" if not feed.next_url().is_empty() else ""])
	return {"ok": true, "code": res.code, "error": "", "feed": feed}


func search_template(host: Node, feed: OpdsFeed) -> String:
	var link := feed.search_link()
	var href := str(link.get("href", ""))
	if href.is_empty():
		return ""
	if href.contains("{searchTerms}"):
		return href
	var at := _prepare(href)
	var res: Dictionary = await BookServerHttp.send(host, at, headers_for(at), HTTPClient.METHOD_GET,
		null, "", 30.0, Callable(), ACCEPT_OPENSEARCH)
	if not res.ok:
		push_warning("[%s] search description %s failed: %s (HTTP %d)" % [tag, redact(at), res.error, int(res.code)])
		return ""
	var template := OpdsFeed.parse_opensearch(res.data as PackedByteArray, at)
	print("[%s] search %s" % [tag, "found" if not template.is_empty() else "description had no Atom template"])
	return template


func download(host: Node, url: String, path: String, on_progress := Callable()) -> Dictionary:
	var at := _prepare(url)
	var res: Dictionary = await BookServerHttp.download(host, at, headers_for(at), path, on_progress, tag)
	if not res.ok:
		push_warning("[%s] download %s failed: %s (HTTP %d)" % [tag, redact(at), res.error, int(res.code)])
	return res


func fetch_page(host: Node, template: String, page: int, to_path: String, max_width := 0) -> Dictionary:
	var at := _prepare(OpdsFeed.page_url(template, page, max_width))
	var res: Dictionary = await BookServerHttp.send(host, at, headers_for(at), HTTPClient.METHOD_GET,
		null, to_path, 60.0)
	if not res.ok:
		DirAccess.remove_absolute(to_path)
		push_warning("[%s] page %d of %s failed: %s (HTTP %d)" % [tag, page, redact(template), res.error,
			int(res.code)])
	return res


func _prepare(url: String) -> String:
	return str(rewrite.call(url)) if rewrite.is_valid() else url


## Hides the query and any path segment of 24 or more characters, which may be a key.
static func redact(url: String) -> String:
	var origin := OpdsFeed.origin_of(url)
	var path := OpdsFeed.path_of(url)
	var parts := path.split("/")
	for i in parts.size():
		if parts[i].length() >= 24:
			parts[i] = "..."
	return origin + "/".join(parts) + ("?..." if url.contains("?") else "")
