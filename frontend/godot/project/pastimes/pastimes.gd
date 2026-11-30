extends RefCounted
## The pastimes (WP6.10): small games to play on the network wait screen, picked from their title
## cards in its top-right pane (views/net_wait.gd). Built in for now; pastimes from mods would need
## sandboxing and are held back (owner, 2026-11-30; STATUS WP6.10).
##
## A pastime is a script whose root is a Control: the host puts it in the 4:3 area and gives it the
## keys when it's clicked. It may define pastime_pause() (the pointer left the area or the window;
## a running game pauses) and pastime_active(on) (false while the wait screen is closed: no sound,
## nothing running).

const LIST := [
	{
		"id": "iso_snake",
		"name": "Iso Snake",
		"card": "res://pastimes/iso_snake/card.png",
		"script": "res://pastimes/iso_snake/iso_snake.gd",
		"credit": "A port of the project owner's HTML5 game",
	},
]
