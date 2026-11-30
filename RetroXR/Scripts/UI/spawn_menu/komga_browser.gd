## Komga on the Books tab over OPDS 1.2. Pressing a title streams the book through
## KomgaPages, and the download button keeps a copy under the cache budget.
class_name KomgaBrowser
extends OpdsBrowser


var _config := KomgaConfig.new()


func _server_name() -> String:
	return "Komga"


func _mark() -> Texture2D:
	return MenuIcons.komga_mark()


## The client is rebuilt from the settings each time, so a changed password or key applies at once.
func _load_config() -> bool:
	_config.load_config()
	_client = KomgaServer.client_for(_config)
	return _config.is_configured()


func _config_identity() -> String:
	return _config.identity()


func _server_url() -> String:
	return _config.base_url


func _cache_dir() -> String:
	return _config.cache_dir()


func _budget_bytes() -> int:
	return _config.cache_budget_bytes()


## OPDS 1.2 lists no series covers, so they come from Komga's REST API.
func _item_of(entry: Dictionary) -> Dictionary:
	var item := super(entry)
	if str(item.get("kind", "")) == "nav" and str(item.cover).is_empty():
		item.cover = KomgaServer.series_cover(_config, str(item.url))
	return item


func _book_key(entry: Dictionary) -> String:
	return KomgaServer.book_id_of(entry)


func _stream_template(stream: Dictionary) -> String:
	return KomgaServer.stream_template(stream)


func _book_stream_path(key: String, pages: int, template: String) -> String:
	return KomgaPages.path_for(key, pages, KomgaServer.relative_to_base(_config, template))


func _describe(res: Dictionary) -> String:
	return KomgaServer.describe_error(res, _config)


func _download_failure(res: Dictionary) -> String:
	return KomgaServer.describe_download_error(res, _config)


func _reading_direction(book: Dictionary) -> bool:
	return await KomgaServer.right_to_left(self, _config, str(book.key))
