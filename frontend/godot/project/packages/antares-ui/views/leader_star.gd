extends Control
## The leader-aboard star (the galaxy map's fleet icons, galaxy/fleets.gd): one of the player's
## leaders is on a ship or in a fleet. On a ship it carries the leader's level inside. A hollow star:
## the leader is on the way and not aboard yet. `add_to` puts one in a control's top-left corner.

const FILL := Color(1.0, 0.84, 0.3)
const EDGE := Color(0.25, 0.16, 0.0)
const DIGIT := Color(0.18, 0.11, 0.0)

## The leader's level (0 the first, shown as 1), or -1 for a plain star.
var level := -1
## Only the outline: the leader is on the way.
var hollow := false


## A star `size` across in `control`'s top-left corner, `inset` in from its edges, with `level`
## inside (-1: none), or `hollow`; clicks pass through.
static func add_to(control: Control, size := 14.0, inset := 2.0, level := -1, hollow := false) -> Control:
	var star: Control = load("res://packages/antares-ui/views/leader_star.gd").new()
	star.name = "LeaderStar"
	star.level = level
	star.hollow = hollow
	star.mouse_filter = Control.MOUSE_FILTER_IGNORE
	star.position = Vector2(inset, inset)
	star.size = Vector2(size, size)
	control.add_child(star)
	return star


## "Commander Hawk, level 3" from a leader's name and level (0 the first), with ", arrives in
## N turns" while `eta` turns remain.
static func describe(name: String, level: int, eta := 0) -> String:
	var text := "%s, level %d" % [name, level + 1]
	if eta > 0:
		text += ", arrives in %d turn%s" % [eta, "" if eta == 1 else "s"]
	return text


## Draws the star on `canvas`, five points around `center`, with `level` inside (-1: none) in
## `font` (null: the theme's default). A star with a level is fuller, so the number fits; a hollow
## one is its outline only.
static func draw_star(canvas: CanvasItem, center: Vector2, radius: float, alpha := 1.0, level := -1, font: Font = null, hollow := false) -> void:
	var inner := 0.45 if level < 0 or hollow else 0.6
	var points := PackedVector2Array()
	for k in 10:
		var r := radius if k % 2 == 0 else radius * inner
		var angle := -PI * 0.5 + k * PI / 5.0
		points.append(center + Vector2(cos(angle), sin(angle)) * r)
	if hollow:
		points.append(points[0])
		canvas.draw_polyline(points, Color(EDGE, alpha * 0.8), maxf(radius * 0.32, 2.5), true)
		canvas.draw_polyline(points, Color(FILL, alpha), maxf(radius * 0.16, 1.25), true)
		return
	canvas.draw_colored_polygon(points, Color(FILL, alpha))
	points.append(points[0])
	canvas.draw_polyline(points, Color(EDGE, alpha), 1.0, true)
	if level >= 0:
		if font == null:
			font = ThemeDB.fallback_font
		var font_size := maxi(int(radius * 1.1), 6)
		var text := str(level + 1)
		var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		var baseline := center.y + radius * 0.12 + (font.get_ascent(font_size) - font.get_descent(font_size)) * 0.5
		canvas.draw_string(font, Vector2(center.x - w * 0.5, baseline), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color(DIGIT, alpha))


func _draw() -> void:
	draw_star(self, size * 0.5, minf(size.x, size.y) * 0.5, 1.0, level, get_theme_default_font(), hollow)
