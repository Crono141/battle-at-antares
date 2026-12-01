extends RefCounted
## The pastimes (WP6.10): small games to play on the network wait screen, picked from their title
## cards in its top-right pane (views/net_wait.gd). Built in for now; pastimes from mods would need
## sandboxing and are held back (owner, 2026-11-30; STATUS WP6.10).
##
## A pastime is a script whose root is a Control: the host puts it in the 4:3 area and gives it the
## keys when it's clicked. It may define pastime_pause() (the pointer left the area or the window;
## a running game pauses) and pastime_active(on) (false while the wait screen is closed: no sound,
## nothing running). Optional: pastime_setup(art, snapshot) (the art service; {"color", "picture"},
## all the game tells a pastime) and pastime_holds_pointer(global_point) (whether the pointer still
## counts as in; without it, the area's rectangle). A pastime with high scores keeps them through
## pastimes/scores.gd and emits scores_changed when it adds one (the title's room shows them).
##
## Two hosts: the network wait (views/net_wait.gd) and the title's Pastimes room
## (pastimes/pastime_room.gd; owner 2026-12-01: the wait's layout, the chat replaced by the picked
## game's high scores).

const LIST := [
	{
		"id": "iso_snake",
		"name": "Iso Snake",
		"card": "res://pastimes/iso_snake/card.png",
		"script": "res://pastimes/iso_snake/iso_snake.gd",
		"credit": "A port of the project owner's HTML5 game",
		"detail": ["diff", "DIFFICULTY"], # the high-score table's last column: entry key, heading
	},
	{
		# WP6.10 (owner, 2026-12-01: named, and in the selector with the others).
		"id": "shmup",
		"name": "Battle at Orion",
		"card": "",
		"script": "res://pastimes/shmup/shmup.gd",
		"credit": "A vertical shooter with your empire's ships",
		"detail": ["waves", "WAVES"],
	},
]


## The pastimes to offer: the finished ones, and those marked "dev" with --dev-pastimes.
static func available() -> Array:
	var dev := "--dev-pastimes" in OS.get_cmdline_user_args() or "--shmup" in OS.get_cmdline_user_args()
	return LIST.filter(func(p: Dictionary): return dev or not bool(p.get("dev", false)))


## Whether the pointer leaving the window pauses `game`. `point` is where it was last seen (canvas
## coordinates) and `view` the window's size. A pastime that says only leaving sideways pauses
## (the shmup, owner 2026-12-01: "regardless of height") pauses only when the pointer went out
## through the left or right edge; the others pause whichever way it went.
static func window_exit_pauses(game: Object, point: Vector2, view: Vector2) -> bool:
	if not game.has_method("pastime_holds_pointer") or not game.pastime_holds_pointer(point):
		return true
	return minf(point.x, view.x - point.x) < minf(point.y, view.y - point.y)
