extends RefCounted
## Mesa writes on a worker. Keep the last good size if a file disappears during the walk.

var _mesa := OS.get_environment("MESA_SHADER_CACHE_DIR")
var _sizes := {}

func scan() -> Dictionary:
	var sizes := {}
	if not _mesa.is_empty():
		_read(_mesa, "mesa", sizes)
	_read("user://shader_cache", "user/shader_cache", sizes)
	_sizes = sizes
	return sizes

func _read(dir: String, prefix: String, sizes: Dictionary) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".tmp") or f in ["index", "marker"]:
			continue
		var path := prefix.path_join(f)
		var file := FileAccess.open(dir.path_join(f), FileAccess.READ)
		if file != null:
			sizes[path] = file.get_length()
		elif _sizes.has(path):
			sizes[path] = _sizes[path]
	for d in DirAccess.get_directories_at(dir):
		_read(dir.path_join(d), prefix.path_join(d), sizes)

## [relative path, bytes before, bytes after, new file]
func changes() -> Array:
	var before := _sizes
	var now := scan()
	var out := []
	for path in now:
		var old := int(before.get(path, 0))
		if not before.has(path) or now[path] > old:
			out.append([path, old, now[path], not before.has(path)])
	return out
