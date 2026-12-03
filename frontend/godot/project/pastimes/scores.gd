extends RefCounted
## The pastimes' high scores (WP6.10): ten a game, best first, in user://pastimes/<id>_scores.json
## (Iso Snake's file from before, unchanged). An entry is {"id", "name", "score"} plus the game's
## own keys (Iso Snake's "time" and "diff", the shmup's "waves"). Smoke runs (--smoke) keep theirs
## in user://smoke_pastimes, away from the player's.

const KEEP := 10


static func folder() -> String:
	return "user://smoke_pastimes" if "--smoke" in OS.get_cmdline_user_args() else "user://pastimes"


static func path(game_id: String) -> String:
	return "%s/%s_scores.json" % [folder(), game_id]


static func load_list(game_id: String) -> Array:
	var p := path(game_id)
	if not FileAccess.file_exists(p):
		return []
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(p))
	return parsed if parsed is Array else []


static func save_list(game_id: String, list: Array) -> void:
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.get("score", 0)) > float(b.get("score", 0)))
	DirAccess.make_dir_recursive_absolute(path(game_id).get_base_dir())
	var f := FileAccess.open(path(game_id), FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(list.slice(0, KEEP)))


static func qualifies(game_id: String, score: int) -> bool:
	var list := load_list(game_id)
	return score > 0 and (list.size() < KEEP or score > int(list.back().get("score", 0)))


## Adds `entry` (an "id" is made for it) and returns that id, or "" when it didn't place.
static func add(game_id: String, entry: Dictionary) -> String:
	var e := entry.duplicate()
	e["id"] = "%d-%d" % [Time.get_ticks_usec(), randi() % 100000]
	var list := load_list(game_id)
	list.append(e)
	save_list(game_id, list)
	var placed := load_list(game_id).any(func(x: Dictionary) -> bool: return x.get("id", "") == e.id)
	return str(e.id) if placed else ""


## The name last typed into any pastime's high-score entry (offered next time).
static func last_name() -> String:
	var p := folder() + "/last_name.txt"
	return FileAccess.get_file_as_string(p).strip_edges() if FileAccess.file_exists(p) else ""


static func remember_name(player_name: String) -> void:
	DirAccess.make_dir_recursive_absolute(folder())
	var f := FileAccess.open(folder() + "/last_name.txt", FileAccess.WRITE)
	if f:
		f.store_string(player_name)
