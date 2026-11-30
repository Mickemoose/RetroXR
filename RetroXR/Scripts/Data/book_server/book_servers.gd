## Maps a streamed book's path to its server kind, so PDFBook never names a server.
## Netplay peers share only the path. Each peer opens the book from its own server
## with its own sign-in, so no credential crosses the network.
class_name BookServers
extends RefCounted


const KAVITA := "kavita"
const KOMGA := "komga"


static func is_remote(path: String) -> bool:
	return KavitaPages.is_remote(path) or KomgaPages.is_remote(path)


static func pages_for(path: String) -> BookServerPages:
	if KavitaPages.is_remote(path):
		return KavitaPages.new()
	if KomgaPages.is_remote(path):
		return KomgaPages.new()
	return null


static func kind_of(path: String) -> String:
	if KavitaPages.is_remote(path):
		return KAVITA
	if KomgaPages.is_remote(path):
		return KOMGA
	return ""


## Every path a netplay peer supplies goes through this.
static func sanitize(path: String) -> String:
	if KavitaPages.is_remote(path):
		return KavitaPages.sanitize(path)
	if KomgaPages.is_remote(path):
		return KomgaPages.sanitize(path)
	return ""


## One server reached two ways (a LAN address and a public one) gives two
## fingerprints, so this only informs a log line.
static func server_fingerprint(kind: String) -> String:
	var cfg: BookServerConfig = null
	match kind:
		KAVITA:
			cfg = KavitaConfig.new()
			(cfg as KavitaConfig).load_config()
		KOMGA:
			cfg = KomgaConfig.new()
			(cfg as KomgaConfig).load_config()
	if cfg == null or not cfg.is_configured():
		return ""
	return cfg.base_url.to_lower().md5_text().left(12)


## Never holds a URL, a key or a password.
static func net_identity(path: String) -> Dictionary:
	var kind := kind_of(path)
	return {"kind": kind, "server": server_fingerprint(kind)} if not kind.is_empty() else {}


static func display_name(kind: String) -> String:
	return {KAVITA: "Kavita", KOMGA: "Komga"}.get(kind, "the book server")
