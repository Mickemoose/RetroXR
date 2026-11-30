## Downloaded books per server and sign-in, kept under a size budget.
## Each identity has its own folder with a `used.json`, and the least recently used
## books go first. Open books and the one just fetched are never removed.
class_name BookServerCache
extends RefCounted


const USED_FILE := "used.json"


static func dir_for(root: String, identity: String) -> String:
	return root.path_join(identity.md5_text())


static func touch(path: String, tag := "BookServerCache") -> void:
	var dir := path.get_base_dir()
	var used := _read_used(dir, tag)
	used[path.get_file()] = Time.get_unix_time_from_system()
	JsonStore.write_dict(dir.path_join(USED_FILE), used, tag)


static func usage_bytes(root: String) -> int:
	var total := 0
	for sub: String in DirAccess.get_directories_at(root):
		for f: String in _books_in(root.path_join(sub)):
			total += _size_of(root.path_join(sub).path_join(f))
	return total


static func evict(dir: String, budget_bytes: int, keep: PackedStringArray, tag := "BookServerCache") -> int:
	# A browser with no cache folder of its own passes "", and "" lists the
	# working folder, which is the project when run from the editor.
	if dir.is_empty() or not dir.is_absolute_path() or dir.begins_with("res://"):
		push_warning("[%s] no budget kept: '%s' is not a cache folder" % [tag, dir])
		return 0
	var books := _books_in(dir)
	var used := _read_used(dir, tag)
	var total := 0
	for f: String in books:
		total += _size_of(dir.path_join(f))
	if total <= budget_bytes:
		return 0
	# A book with no record counts as oldest.
	books.sort_custom(func(a: String, b: String) -> bool:
		return float(used.get(a, 0.0)) < float(used.get(b, 0.0)))
	var removed := 0
	for f: String in books:
		if total <= budget_bytes:
			break
		var path := dir.path_join(f)
		if keep.has(path) or keep.has(ProjectSettings.globalize_path(path)):
			continue
		var size := _size_of(path)
		if DirAccess.remove_absolute(path) == OK:
			total -= size
			removed += 1
			used.erase(f)
			print("[%s] removed %s (%s), least recently used" % [tag, f, ByteSize.human(size)])
	JsonStore.write_dict(dir.path_join(USED_FILE), used, tag)
	if total > budget_bytes:
		print("[%s] still %s over the budget: the rest are open in the room" % [tag, ByteSize.human(total - budget_bytes)])
	return removed


static func _books_in(dir: String) -> Array[String]:
	var out: Array[String] = []
	for f: String in DirAccess.get_files_at(dir):
		if f == USED_FILE or f.ends_with(".part") or f.ends_with(".page") or f.ends_with(".tmp"):
			continue
		out.append(f)
	return out


static func _read_used(dir: String, tag: String) -> Dictionary:
	return JsonStore.read_dict(dir.path_join(USED_FILE), tag)


static func _size_of(path: String) -> int:
	var f := FileAccess.open(path, FileAccess.READ)
	return f.get_length() if f else 0
