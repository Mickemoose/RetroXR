## One OPDS 1.2 feed with its OPDS-PSE links, parsed into Dictionaries.
## An entry is {id, title, updated, summary, authors, links} and a link is
## {rel, href, type, title, length, count, last_read}, with every href absolute.
## Namespaces are matched by URI because a server may bind PSE to any prefix.
class_name OpdsFeed
extends RefCounted


const NS_ATOM := "http://www.w3.org/2005/Atom"
const NS_PSE := "http://vaemendis.net/opds-pse/ns"
const NS_OPENSEARCH := "http://a9.com/-/spec/opensearch/1.1/"
const REL_ACQUISITION := "http://opds-spec.org/acquisition"
const REL_STREAM := "http://vaemendis.net/opds-pse/stream"
const REL_THUMBNAIL := "http://opds-spec.org/image/thumbnail"
const REL_IMAGE := "http://opds-spec.org/image"
## Stanza's older names for the two images, which some servers still send.
const REL_STANZA_THUMBNAIL := "x-stanza-cover-image-thumbnail"
const REL_STANZA_IMAGE := "x-stanza-cover-image"
const TYPE_OPENSEARCH := "application/opensearchdescription+xml"

var url := ""
var id := ""
var title := ""
var updated := ""
var links: Array[Dictionary] = []
var entries: Array[Dictionary] = []


## Returns null when the bytes are not an Atom feed, such as an HTML login page.
static func parse(bytes: PackedByteArray, from_url: String) -> OpdsFeed:
	var parser := XMLParser.new()
	if bytes.is_empty() or parser.open_buffer(bytes) != OK:
		return null
	var feed := OpdsFeed.new()
	feed.url = from_url
	var scopes: Array[Dictionary] = [{}]
	var open: Array[String] = []
	var entry := {}
	var author := ""
	var capture := ""
	var capture_depth := -1
	var text := ""
	var seen_root := false
	while parser.read() == OK:
		match parser.get_node_type():
			XMLParser.NODE_ELEMENT:
				var scope := _scope_of(parser, scopes.back())
				var qname := _qualify(parser.get_node_name(), scope, true)
				var depth := open.size()
				if not seen_root:
					seen_root = true
					if qname != "{%s}feed" % NS_ATOM:
						return null
				var in_entry := not entry.is_empty() or (depth == 1 and qname == "{%s}entry" % NS_ATOM)
				if depth == 1 and qname == "{%s}entry" % NS_ATOM:
					entry = {"id": "", "title": "", "updated": "", "summary": "", "authors": [], "links": []}
				elif qname == "{%s}link" % NS_ATOM and (depth == 1 or (depth == 2 and in_entry)):
					var link := _link_of(parser, scope, from_url)
					if depth == 1:
						feed.links.append(link)
					else:
						(entry["links"] as Array).append(link)
				elif capture.is_empty() and _is_text_field(qname, depth, in_entry):
					capture = qname
					capture_depth = depth
					text = ""
				if not parser.is_empty():
					scopes.append(scope)
					open.append(qname)
			XMLParser.NODE_TEXT, XMLParser.NODE_CDATA:
				if not capture.is_empty():
					# CDATA's text is the node's name in Godot's parser.
					text += parser.get_node_data() if parser.get_node_type() == XMLParser.NODE_TEXT \
						else parser.get_node_name()
			XMLParser.NODE_ELEMENT_END:
				if open.is_empty():
					continue
				var qname: String = open.pop_back()
				scopes.pop_back()
				var depth := open.size()
				if qname == capture and depth == capture_depth:
					var value := text.strip_edges()
					var local := qname.get_slice("}", 1)
					if entry.is_empty():
						match local:
							"id": feed.id = value
							"title": feed.title = value
							"updated": feed.updated = value
					elif local == "name":
						author = value
					else:
						entry[local] = value
					capture = ""
					capture_depth = -1
				if depth == 2 and qname == "{%s}author" % NS_ATOM and not author.is_empty():
					(entry["authors"] as Array).append(author)
					author = ""
				if depth == 1 and qname == "{%s}entry" % NS_ATOM:
					feed.entries.append(entry)
					entry = {}
	return feed if seen_root else null


func link(rel: String) -> Dictionary:
	for l: Dictionary in links:
		if str(l.rel) == rel:
			return l
	return {}


func next_url() -> String:
	return str(link("next").get("href", ""))


## Some servers link a {searchTerms} template here instead of an OpenSearch description.
func search_link() -> Dictionary:
	return link("search")


static func navigation_href(entry: Dictionary) -> String:
	if is_publication(entry):
		return ""
	for l: Dictionary in entry.get("links", []):
		var type := str(l.type).to_lower()
		var rel := str(l.rel)
		# A "complete entry" document repeats this entry, so it is skipped.
		if type.begins_with("application/atom+xml") and not type.contains("type=entry") \
				and rel != "self" and not rel.begins_with("http://opds-spec.org/image"):
			return str(l.href)
	return ""


static func is_publication(entry: Dictionary) -> bool:
	return not acquisition(entry).is_empty() or not stream(entry).is_empty()


static func acquisition(entry: Dictionary) -> Dictionary:
	var best := {}
	var best_rank := 99
	for l: Dictionary in entry.get("links", []):
		var rel := str(l.rel)
		if rel != REL_ACQUISITION and not rel.begins_with(REL_ACQUISITION + "/"):
			continue
		var kind := rel.trim_prefix(REL_ACQUISITION).trim_prefix("/")
		var rank: int = {"": 0, "open-access": 0, "borrow": 2, "subscribe": 3, "buy": 4, "sample": 5}.get(kind, 6)
		if rank < best_rank:
			best = l
			best_rank = rank
	return best


static func stream(entry: Dictionary) -> Dictionary:
	for l: Dictionary in entry.get("links", []):
		if str(l.rel) == REL_STREAM and str(l.href).contains("{pageNumber}"):
			return l
	return {}


static func cover_href(entry: Dictionary) -> String:
	for want: Array in [[REL_THUMBNAIL, REL_STANZA_THUMBNAIL], [REL_IMAGE, REL_STANZA_IMAGE]]:
		for l: Dictionary in entry.get("links", []):
			if str(l.rel) in want:
				return str(l.href)
	return ""


## PSE counts pages from 0.
static func page_url(template: String, page: int, max_width := 0) -> String:
	var out := template.replace("{pageNumber}", str(page))
	return out.replace("{maxWidth}", str(max_width) if max_width > 0 else "")


static func parse_opensearch(bytes: PackedByteArray, from_url: String) -> String:
	var parser := XMLParser.new()
	if bytes.is_empty() or parser.open_buffer(bytes) != OK:
		return ""
	var scopes: Array[Dictionary] = [{}]
	var fallback := ""
	while parser.read() == OK:
		if parser.get_node_type() == XMLParser.NODE_ELEMENT_END:
			if scopes.size() > 1:
				scopes.pop_back()
			continue
		if parser.get_node_type() != XMLParser.NODE_ELEMENT:
			continue
		var scope := _scope_of(parser, scopes.back())
		if not parser.is_empty():
			scopes.append(scope)
		if _qualify(parser.get_node_name(), scope, true) != "{%s}Url" % NS_OPENSEARCH:
			continue
		var template := parser.get_named_attribute_value_safe("template")
		if not template.contains("{searchTerms}"):
			continue
		var type := parser.get_named_attribute_value_safe("type").to_lower()
		if type.begins_with("application/atom+xml"):
			return resolve(from_url, template)
		if fallback.is_empty():
			fallback = resolve(from_url, template)
	return fallback


static func search_url(template: String, terms: String) -> String:
	var out := template.replace("{searchTerms}", terms.strip_edges().uri_encode())
	var re := RegEx.create_from_string("\\{[^}]*\\}")
	return re.sub(out, "", true)


## Resolves the RFC 3986 reference forms that feeds use.
static func resolve(base: String, href: String) -> String:
	var h := href.strip_edges()
	if h.is_empty():
		return base
	if RegEx.create_from_string("^[A-Za-z][A-Za-z0-9+.-]*:").search(h) != null:
		return h
	var origin := origin_of(base)
	var scheme := base.get_slice(":", 0)
	if h.begins_with("//"):
		return scheme + ":" + h
	var base_path := path_of(base)
	if h.begins_with("#"):
		return base.get_slice("#", 0) + h
	if h.begins_with("?"):
		return origin + base_path + h
	var path := h
	var tail := ""
	var cut := h.find("?")
	if cut >= 0:
		path = h.substr(0, cut)
		tail = h.substr(cut)
	if not path.begins_with("/"):
		path = base_path.substr(0, base_path.rfind("/") + 1) + path
	return origin + _remove_dots(path) + tail


static func origin_of(url: String) -> String:
	var at := url.find("://")
	if at <= 0:
		return ""
	var scheme := url.substr(0, at).to_lower()
	var rest := url.substr(at + 3)
	var end := rest.length()
	for c: String in ["/", "?", "#"]:
		var i := rest.find(c)
		if i >= 0 and i < end:
			end = i
	var authority := rest.substr(0, end).to_lower()
	# Credentials in the URL are not part of where it goes.
	authority = authority.get_slice("@", authority.get_slice_count("@") - 1)
	if (scheme == "http" and authority.ends_with(":80")) or (scheme == "https" and authority.ends_with(":443")):
		authority = authority.substr(0, authority.rfind(":"))
	return scheme + "://" + authority


static func path_of(url: String) -> String:
	var rest := url.substr(url.find("://") + 3) if url.contains("://") else url
	var start := rest.find("/")
	if start < 0:
		return "/"
	var path := rest.substr(start)
	for c: String in ["?", "#"]:
		var i := path.find(c)
		if i >= 0:
			path = path.substr(0, i)
	return path


static func _remove_dots(path: String) -> String:
	var out: PackedStringArray = []
	var parts := path.split("/")
	for i in parts.size():
		var part := parts[i]
		if part == ".":
			if i == parts.size() - 1:
				out.append("")
			continue
		if part == "..":
			if out.size() > 1:
				out.remove_at(out.size() - 1)
			if i == parts.size() - 1:
				out.append("")
			continue
		out.append(part)
	return "/".join(out)


static func _is_text_field(qname: String, depth: int, in_entry: bool) -> bool:
	if not qname.begins_with("{%s}" % NS_ATOM):
		return false
	var local := qname.get_slice("}", 1)
	if depth == 1:
		return local in ["id", "title", "updated"]
	if depth == 2 and in_entry:
		return local in ["id", "title", "updated", "summary", "content"]
	return depth == 3 and in_entry and local == "name"


static func _link_of(parser: XMLParser, scope: Dictionary, from_url: String) -> Dictionary:
	var link := {"rel": "alternate", "href": "", "type": "", "title": "", "length": 0, "count": -1, "last_read": -1}
	for i in parser.get_attribute_count():
		var name := parser.get_attribute_name(i)
		if name == "xmlns" or name.begins_with("xmlns:"):
			continue
		var value := parser.get_attribute_value(i)
		var qname := _qualify(name, scope, false)
		match qname:
			"rel": link.rel = value
			"href": link.href = resolve(from_url, value)
			"type": link.type = value
			"title": link.title = value
			"length": link.length = value.to_int()
		if qname == "{%s}count" % NS_PSE:
			link.count = value.to_int()
		elif qname == "{%s}lastRead" % NS_PSE:
			link.last_read = value.to_int()
	return link


static func _scope_of(parser: XMLParser, parent: Dictionary) -> Dictionary:
	var scope := parent
	var copied := false
	for i in parser.get_attribute_count():
		var name := parser.get_attribute_name(i)
		if name != "xmlns" and not name.begins_with("xmlns:"):
			continue
		if not copied:
			scope = parent.duplicate()
			copied = true
		scope["" if name == "xmlns" else name.substr(6)] = parser.get_attribute_value(i)
	return scope


## An unprefixed element takes the default namespace. An unprefixed attribute has none.
static func _qualify(name: String, scope: Dictionary, is_element: bool) -> String:
	var colon := name.find(":")
	if colon < 0:
		if is_element and scope.has(""):
			return "{%s}%s" % [scope[""], name]
		return name
	var prefix := name.substr(0, colon)
	return "{%s}%s" % [scope.get(prefix, prefix), name.substr(colon + 1)]
