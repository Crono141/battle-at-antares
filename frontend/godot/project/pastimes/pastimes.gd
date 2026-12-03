extends RefCounted
## The pastimes (WP6.10): small games to play on the network wait screen, picked from their title
## cards in its top-right pane (views/net_wait.gd). Iso Snake is built in; the others come from
## packages (WP6.12, owner 2026-12-02), as Battle to Orion does (packages/battle-to-orion).
##
## A pastime is a script whose root is a Control: the host puts it in the 4:3 area and gives it the
## keys when it's clicked. It may define pastime_pause() (the pointer left the area or the window;
## a running game pauses) and pastime_active(on) (false while the wait screen is closed: no sound,
## nothing running). Optional: pastime_setup(art, snapshot) (the art service; {"color", "picture"},
## all the game tells a pastime) and pastime_holds_pointer(global_point) (whether the pointer still
## counts as in; without it, the area's rectangle). A pastime with high scores keeps them through
## res://pastimes/scores.gd and emits scores_changed when it adds one (the title's room shows them).
##
## Two hosts: the network wait (views/net_wait.gd) and the title's Pastimes room
## (pastimes/pastime_room.gd; owner 2026-12-01: the wait's layout, the chat replaced by the picked
## game's high scores).
##
## Pastimes from packages (WP6.12): a package's Godot pack (godot/<id>.zip, a plain zip of
## packages/<id>/) holds res://packages/<id>/pastimes.gd with a `LIST` like the one below, each
## "card" and "script" relative to the package's folder. Found only in enabled packages (as themes
## are, themes.gd). A package that holds only Godot files is art-only to the engine: saves and
## network games don't record it, so players need not have the same pastimes. GDScript can't be
## sandboxed: a pastime runs with the game's own rights, as a theme or UI package does, and the
## launcher says so. Guide: docs/content/authoring-mods/pastimes.md.

const LIST := [
	{
		"id": "iso_snake",
		"name": "Iso Snake",
		"card": "res://pastimes/iso_snake/card.png",
		"script": "res://pastimes/iso_snake/iso_snake.gd",
		"credit": "A port of the project owner's HTML5 game",
		"detail": ["diff", "DIFFICULTY"], # the high-score table's last column: entry key, heading
	},
]

## The enabled packages' pastimes, highest priority first (set_packages).
static var _from_packages: Array = []


## The frontend calls this with the enabled packages (highest priority first) at the start and
## whenever they change. An id already offered (built in, or by a higher package) is skipped.
static func set_packages(package_ids: PackedStringArray) -> void:
	_from_packages = []
	var seen := {}
	for p: Dictionary in LIST:
		seen[p.id] = true
	for id in package_ids:
		var dir := "res://packages/%s" % id
		var path := dir + "/pastimes.gd"
		if not FileAccess.file_exists(path) and not ResourceLoader.exists(path):
			continue
		var script: GDScript = load(path)
		if script == null or not script.get_script_constant_map().has("LIST"):
			push_warning("pastimes: %s has no LIST" % path)
			continue
		for entry in script.get_script_constant_map()["LIST"]:
			if not entry is Dictionary or not entry.has("id") or not entry.has("script") or seen.has(str(entry.id)):
				continue
			var p: Dictionary = entry.duplicate(true)
			p["package"] = id
			p["script"] = _in(dir, str(p.script))
			p["card"] = _in(dir, str(p.get("card", "")))
			p["name"] = str(p.get("name", p.id))
			seen[str(p.id)] = true
			_from_packages.append(p)


static func _in(dir: String, path: String) -> String:
	if path == "" or path.begins_with("res://"):
		return path
	return dir + "/" + path


## The pastimes to offer: the built-in ones and the enabled packages', without those marked "dev"
## unless --dev-pastimes.
static func available() -> Array:
	var dev := "--dev-pastimes" in OS.get_cmdline_user_args() or "--shmup" in OS.get_cmdline_user_args()
	return (LIST + _from_packages).filter(func(p: Dictionary): return dev or not bool(p.get("dev", false)))


## A card's picture: an imported one (built in), or a PNG read straight from a package's zip (a
## plain zip has no import data, so load() can't take it). Null without one.
static func card_texture(p: Dictionary) -> Texture2D:
	var path := str(p.get("card", ""))
	if path == "":
		return null
	if ResourceLoader.exists(path):
		return load(path)
	if FileAccess.file_exists(path):
		var image := Image.load_from_file(path)
		if image != null and not image.is_empty():
			return ImageTexture.create_from_image(image)
	return null


## Whether the pointer leaving the window pauses `game`. `point` is where it was last seen (canvas
## coordinates) and `view` the window's size. A pastime that says only leaving sideways pauses
## (the shmup, owner 2026-12-01: "regardless of height") pauses only when the pointer went out
## through the left or right edge; the others pause whichever way it went.
static func window_exit_pauses(game: Object, point: Vector2, view: Vector2) -> bool:
	if not game.has_method("pastime_holds_pointer") or not game.pastime_holds_pointer(point):
		return true
	return minf(point.x, view.x - point.x) < minf(point.y, view.y - point.y)
