## Settings every book server shares. KavitaConfig and KomgaConfig add their sign-in and file.
class_name BookServerConfig
extends RefCounted


var base_url: String = ""
var enabled: bool = false
## Streamed pages do not count toward the budget.
var cache_budget_gb: float = 5.0


func is_configured() -> bool:
	return enabled and not base_url.is_empty()


func is_encrypted() -> bool:
	return base_url.is_empty() or base_url.begins_with("https://")


func cache_budget_bytes() -> int:
	return int(cache_budget_gb * 1024.0 * 1024.0 * 1024.0)


## Downloads and covers are kept per identity, so a second account never sees the first's.
func identity() -> String:
	return base_url


func auth_headers() -> PackedStringArray:
	return PackedStringArray()


func save_config() -> bool:
	return false
