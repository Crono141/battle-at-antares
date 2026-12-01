extends RefCounted
## Where things carried on the pointer sit (colonists picked up on the colony pane, the colonies
## list and the races panel). Play-test item 25 (owner, 2026-11-30): beside the game's hand, not
## under it. The hand is 24 game pixels at twice the interface scale (AntaresGame::Apply_Cursor),
## about 48 px of interface, and its body fills the top-left 20x17 of them; at (10, 6) it covered
## the colonists.


static func offset(node: CanvasItem) -> Vector2:
	var scale := maxf(node.get_window().content_scale_factor, 0.01)
	var hand := 24.0 * maxf(1.0, scale * 2.0) / scale
	return Vector2(hand * 0.85, hand * 0.2)
