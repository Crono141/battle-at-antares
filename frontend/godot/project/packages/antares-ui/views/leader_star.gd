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


## "Hawk, level 3" from a leader's name and level (0 the first), with ", arrives in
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
	if name == &"InTransit":
		_draw_transit()
		return
	draw_star(self, size * 0.5, minf(size.x, size.y) * 0.5, 1.0, level, get_theme_default_font(), hollow)


# ---- Leader portraits: the level star in the corner; a leader on the way in black and white,
# with "IN TRANSIT" and the turns left in red across the picture between two lines (the original
# prints the turns there, OFFICER::Print_ETA_On_Officer_Picture).

const TRANSIT_RED := Color(0.95, 0.2, 0.15)
const GREY_SHADER := """shader_type canvas_item;
void fragment() {
	float g = dot(COLOR.rgb, vec3(0.299, 0.587, 0.114));
	COLOR = vec4(vec3(g * 0.85), COLOR.a);
}
"""
static var _grey: ShaderMaterial


## Marks `portrait` (a control showing a leader's picture) from `card` (a leader card: `level`,
## `arriving`): the level star `star_size` across in its corner (0: none), or, while the leader is
## on the way, grey with the banner (`banner` false, for small pictures or where the turns show
## beside it: grey with a hollow star instead). Called again, it replaces the marks it made; an
## empty card clears them.
static func decorate_portrait(portrait: CanvasItem, card: Dictionary, star_size := 18.0, banner := true) -> void:
	for child in portrait.get_children():
		if child.name in [&"LeaderStar", &"InTransit"]:
			portrait.remove_child(child)
			child.queue_free()
	var arriving := int(card.get("arriving", 0))
	if card.is_empty():
		portrait.material = null
		return
	if arriving > 0:
		if _grey == null:
			var shader := Shader.new()
			shader.code = GREY_SHADER
			_grey = ShaderMaterial.new()
			_grey.shader = shader
		portrait.material = _grey
		if banner and portrait is Control:
			var mark: Control = load("res://packages/antares-ui/views/leader_star.gd").new()
			mark.name = "InTransit"
			mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
			mark.set_meta("turns", arriving)
			mark.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			portrait.add_child(mark)
		elif portrait is Control and star_size > 0.0:
			add_to(portrait, star_size, 1.0, -1, true)
		return
	portrait.material = null
	if portrait is Control and star_size > 0.0:
		add_to(portrait, star_size, 1.0, int(card.get("level", 0)))


func _draw_transit() -> void:
	var font := get_theme_default_font()
	var turns := int(get_meta("turns", 0))
	var lines: Array[String] = ["IN TRANSIT", "%d TURN%s" % [turns, "" if turns == 1 else "S"]]
	var font_size := clampi(int(size.x / 6.0), 8, 16)
	var line_h := font.get_height(font_size)
	var band := Rect2(0.0, size.y * 0.62 - line_h, size.x, line_h * 2.0 + 4.0)
	draw_rect(band, Color(0, 0, 0, 0.55))
	draw_line(band.position, Vector2(band.end.x, band.position.y), TRANSIT_RED, 1.0)
	draw_line(Vector2(band.position.x, band.end.y), band.end, TRANSIT_RED, 1.0)
	for n in lines.size():
		var y := band.position.y + 2.0 + line_h * n + font.get_ascent(font_size)
		draw_string_outline(font, Vector2(0.0, y), lines[n], HORIZONTAL_ALIGNMENT_CENTER, size.x, font_size, 3, Color.BLACK)
		draw_string(font, Vector2(0.0, y), lines[n], HORIZONTAL_ALIGNMENT_CENTER, size.x, font_size, TRANSIT_RED)
