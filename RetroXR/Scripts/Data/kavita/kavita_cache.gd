## KavitaCache: the books downloaded from Kavita, kept under a size budget.
##
## Each server and key has its own folder (user://kavita_cache/<md5>/). The
## budget and its record are BookServerCache's, shared with every book server.
class_name KavitaCache
extends RefCounted


const ROOT := "user://kavita_cache"
const USED_FILE := BookServerCache.USED_FILE


static func dir_for(config: KavitaConfig) -> String:
	return BookServerCache.dir_for(ROOT, config.identity())


## Mark a book as just used, so it is the last to go.
static func touch(path: String) -> void:
	BookServerCache.touch(path, "KavitaCache")


## Bytes the downloaded books take, over every server's folder.
static func usage_bytes() -> int:
	return BookServerCache.usage_bytes(ROOT)


## Remove the least recently used books in `dir` until it fits `budget_bytes`.
## `keep` are file paths never removed (open books, the one just fetched).
## Returns how many went.
static func evict(dir: String, budget_bytes: int, keep: PackedStringArray) -> int:
	return BookServerCache.evict(dir, budget_bytes, keep, "KavitaCache")
