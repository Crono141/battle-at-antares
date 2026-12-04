## Loads every GDScript in the project, so a parse or compile error anywhere fails the check, not only
## in the scripts a run happens to reach. Run by tools/ci/check_godot_project.sh:
##   godot --headless --path <project> -s res://check_scripts.gd
extends SceneTree

var _failed: Array[String] = []


func _initialize() -> void:
	var count := 0
	for path in _scripts("res://"):
		if path == "res://check_scripts.gd":
			continue
		count += 1
		var script := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as Script
		if script == null or not script.can_instantiate():
			_failed.append(path)
	print("check_scripts: %d scripts, %d failed" % [count, _failed.size()])
	for path in _failed:
		printerr("check_scripts: FAILED ", path)
	quit(1 if not _failed.is_empty() else 0)


func _scripts(dir: String) -> Array[String]:
	var found: Array[String] = []
	for sub in DirAccess.get_directories_at(dir):
		if not sub.begins_with("."):
			found.append_array(_scripts(dir.path_join(sub)))
	for file in DirAccess.get_files_at(dir):
		if file.get_extension() == "gd":
			found.append(dir.path_join(file))
	return found
