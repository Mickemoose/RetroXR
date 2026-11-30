## The Komga server the Books tab reads over OPDS, saved beside romm_config.json.
## Komga takes an API key (X-API-Key, Komga 1.20 and later) or a username and password
## over HTTP Basic. The password is kept only while Basic is chosen, and neither is logged.
class_name KomgaConfig
extends BookServerConfig


const AUTH_API_KEY := "api_key"
const AUTH_BASIC := "basic"
const CACHE_ROOT := "user://komga_cache"
const CATALOG_PATH := "/opds/v1.2/catalog"

var auth_mode := AUTH_API_KEY
var api_key := ""
var username := ""
var password := ""


func is_configured() -> bool:
	if not enabled or base_url.is_empty():
		return false
	if auth_mode == AUTH_BASIC:
		return not username.is_empty() and not password.is_empty()
	return not api_key.is_empty()


## The password is left out, so a changed password keeps the downloads.
func identity() -> String:
	return "%s\n%s\n%s" % [base_url, auth_mode, username if auth_mode == AUTH_BASIC else api_key]


func auth_headers() -> PackedStringArray:
	if auth_mode == AUTH_BASIC:
		if username.is_empty():
			return PackedStringArray()
		return PackedStringArray(["Authorization: Basic " + Marshalls.utf8_to_base64(username + ":" + password)])
	if api_key.is_empty():
		return PackedStringArray()
	return PackedStringArray(["X-API-Key: " + api_key])


func catalog_url() -> String:
	return base_url + CATALOG_PATH


func cache_dir() -> String:
	return BookServerCache.dir_for(CACHE_ROOT, identity())


## Komga may sit under a sub-path, so a pasted OPDS or API URL is cut back at `/opds/` or `/api/`.
static func normalize_url(raw: String) -> String:
	var url := raw.strip_edges()
	var lower := url.to_lower()
	for marker: String in ["/opds/", "/api/v1/", "/api/v2/"]:
		var at := lower.find(marker)
		if at > 0:
			url = url.left(at)
			break
	return RommConfig.normalize_url(url)


func load_config() -> void:
	# parse_dict returns null for an unreadable file, so a stored key is kept.
	var raw: Variant = JsonStore.parse_dict(config_path(), "KomgaConfig")
	if raw == null:
		return
	var data: Dictionary = raw
	base_url = normalize_url(JsonStore.get_string(data, "base_url", ""))
	auth_mode = AUTH_BASIC if JsonStore.get_string(data, "auth_mode", AUTH_API_KEY) == AUTH_BASIC else AUTH_API_KEY
	api_key = JsonStore.get_string(data, "api_key", "").strip_edges()
	username = JsonStore.get_string(data, "username", "").strip_edges()
	password = JsonStore.get_string(data, "password", "")
	enabled = JsonStore.get_bool(data, "enabled", false)
	cache_budget_gb = maxf(JsonStore.get_float(data, "cache_budget_gb", 5.0), 0.1)
	print("[KomgaConfig] Loaded config (server=%s enabled=%s sign-in=%s %s)" % [base_url, enabled, auth_mode,
		"set" if is_configured() or not enabled else "incomplete"])


func save_config() -> bool:
	var path := config_path()
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	return JsonStore.write_dict(path, {
		"base_url": base_url,
		"auth_mode": auth_mode,
		"api_key": api_key,
		"username": username,
		"password": password if auth_mode == AUTH_BASIC else "",
		"enabled": enabled,
		"cache_budget_gb": cache_budget_gb,
	}, "KomgaConfig")


static func config_path() -> String:
	return RomLibrary.default_roms_root().path_join("komga_config.json")
