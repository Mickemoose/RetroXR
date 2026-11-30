## A book read off a server page by page with nothing downloaded first. A subclass
## learns the page count, shape and read progress in `open` and fetches a page in `_fetch`.
class_name BookServerPages
extends RefCounted


## A turn prefetches about fifteen full-size scans. Four at a time keeps the network busy.
const MAX_FETCHES := 4

var page_total := 0
var page_size := Vector2i(2, 3)
## The server's read position for this sign-in when the book opened, or NONE.
var server_progress := BookServerProgress.NONE
var progress: BookServerProgress = null
var _active := 0


func server_name() -> String:
	return "the server"


## A saved room or a netplay host may hold a book from a server this device does not know.
func not_set_up_message() -> String:
	return "This book streams from %s.\nSet up %s under OPTIONS > Books to read it here." % [server_name(),
		server_name()]


func not_found_message() -> String:
	return "This book is not on your %s server." % server_name()


## Returns "" when the book opened, else the reason.
func open(_host: Node, _path: String) -> String:
	await Engine.get_main_loop().process_frame
	return "Not a book on a server"


func fetch_page(host: Node, page: int, to_path: String) -> Dictionary:
	while _active >= MAX_FETCHES:
		if not is_instance_valid(host) or not host.is_inside_tree():
			return {"ok": false, "code": 0, "error": "book gone", "data": null}
		await host.get_tree().process_frame
	_active += 1
	var res: Dictionary = await _fetch(host, page, to_path)
	_active -= 1
	return res


func describe_error(res: Dictionary) -> String:
	return str(res.get("error", "no reply"))


## A page still waiting to be written to the server is sent now.
func close() -> void:
	if progress != null:
		progress.close()


## The tree's root outlives the book, so the last page is written even after the book is removed.
static func _write_host() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root if tree != null else null


func _fetch(_host: Node, _page: int, _to_path: String) -> Dictionary:
	await Engine.get_main_loop().process_frame
	return {"ok": false, "code": 0, "error": "not a book on a server", "data": null}


static func decode_image(bytes: PackedByteArray) -> Image:
	return BookServerHttp.decode_image(bytes)


static func image_size(b: PackedByteArray) -> Vector2i:
	match BookServerHttp.image_extension(b):
		"png":
			if b.size() >= 24:
				return Vector2i(_be32(b, 16), _be32(b, 20))
		"jpg":
			var i := 2
			while i + 9 < b.size():
				if b[i] != 0xFF:
					i += 1
					continue
				var marker := b[i + 1]
				if marker == 0xFF:
					i += 1
					continue
				# Markers with no length: start of image, TEM and the restarts.
				if marker == 0xD8 or marker == 0x01 or (marker >= 0xD0 and marker <= 0xD7):
					i += 2
					continue
				# A start of frame holds the size. C4, C8 and CC share the range and are not frames.
				if marker >= 0xC0 and marker <= 0xCF and marker != 0xC4 and marker != 0xC8 and marker != 0xCC:
					return Vector2i((b[i + 7] << 8) | b[i + 8], (b[i + 5] << 8) | b[i + 6])
				i += 2 + ((b[i + 2] << 8) | b[i + 3])
		"webp":
			if b.size() < 30:
				return Vector2i.ZERO
			match b.slice(12, 16).get_string_from_ascii():
				"VP8 ":
					return Vector2i((b[26] | (b[27] << 8)) & 0x3FFF, (b[28] | (b[29] << 8)) & 0x3FFF)
				"VP8L":
					var bits := b[21] | (b[22] << 8) | (b[23] << 16) | (b[24] << 24)
					return Vector2i((bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1)
				"VP8X":
					return Vector2i(1 + (b[24] | (b[25] << 8) | (b[26] << 16)),
						1 + (b[27] | (b[28] << 8) | (b[29] << 16)))
	return Vector2i.ZERO


static func _be32(b: PackedByteArray, at: int) -> int:
	return (b[at] << 24) | (b[at + 1] << 16) | (b[at + 2] << 8) | b[at + 3]
