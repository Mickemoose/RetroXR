## KavitaArtCache: series and book covers for the Books tab's Kavita list.
##
## BookServerArtCache does the fetching, decoding and keeping. This names where
## Kavita keeps a cover: /api/Image/*-cover, which reads the key from the
## `apiKey` query parameter (an <img> tag cannot send a header), so the key goes
## in the URL as well as the header. Neither URL nor key is ever logged.
class_name KavitaArtCache
extends BookServerArtCache


var _config: KavitaConfig


func setup(config: KavitaConfig) -> void:
	_config = config
	setup_server(KavitaCache.dir_for(config), config.identity(),
		func(_url: String) -> PackedStringArray: return config.auth_headers(), "Kavita")


## The cover if it is in memory, else null and a fetch starts; art_ready follows.
## `kind` is "series" or "chapter".
func get_or_request(kind: String, id: int, revision: String = "") -> Texture2D:
	if _config == null or id <= 0:
		return null
	var param := "seriesId" if kind == "series" else "chapterId"
	var url := "%s/api/Image/%s-cover?%s=%d&apiKey=%s" % [
		_config.base_url, kind, param, id, _config.auth_key.uri_encode()]
	return get_or_fetch("%s:%d" % [kind, id], url, revision)
