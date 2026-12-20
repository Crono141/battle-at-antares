extends Control
## The leader-aboard star (the galaxy map's fleet icons, galaxy/fleets.gd): one of the player's
## leaders is on a ship or in a fleet. On a ship it carries the leader's level inside. A hollow star:
## the leader is on the way and not aboard yet. `add_to` puts one in a control's top-left corner.
##
## The colours are the theme's, of the type "LeaderStar": fill_color, outline_color, font_color
## (the level) and arriving_color (multiplies a portrait greyed while its leader is on the way);
## a theme without them gets the values below.

const THEME_TYPE := &"LeaderStar"
const FILL := Color(1.0, 0.84, 0.3)
const EDGE := Color(0.25, 0.16, 0.0)
const DIGIT := Color(0.18, 0.11, 0.0)
const ARRIVING := Color(0.85, 0.85, 0.85)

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


## The theme colour `name` of the type "LeaderStar", or `fallback` where the theme has none. The
## theme is that of `node`'s nearest Control or Window: a Node2D takes none of its own.
static func colour(node: Node, name: StringName, fallback: Color) -> Color:
	while node != null and not (node is Control or node is Window):
		node = node.get_parent()
	if node is Control and (node as Control).has_theme_color(name, THEME_TYPE):
		return (node as Control).get_theme_color(name, THEME_TYPE)
	if node is Window and (node as Window).has_theme_color(name, THEME_TYPE):
		return (node as Window).get_theme_color(name, THEME_TYPE)
	return fallback


## Draws the star on `canvas`, five points around `center`, with `level` inside (-1: none) in
## `font` (null: the theme's default). A star with a level is fuller, so the number fits; a hollow
## one is its outline only. Its colours come from `theme_from`'s theme (null: `canvas`'s), for a
## canvas outside the themed controls.
static func draw_star(canvas: CanvasItem, center: Vector2, radius: float, alpha := 1.0, level := -1, font: Font = null, hollow := false, theme_from: Node = null) -> void:
	var source: Node = theme_from if theme_from != null else canvas
	var fill := colour(source, &"fill_color", FILL)
	var edge := colour(source, &"outline_color", EDGE)
	var inner := 0.45 if level < 0 or hollow else 0.6
	var points := PackedVector2Array()
	for k in 10:
		var r := radius if k % 2 == 0 else radius * inner
		var angle := -PI * 0.5 + k * PI / 5.0
		points.append(center + Vector2(cos(angle), sin(angle)) * r)
	if hollow:
		points.append(points[0])
		canvas.draw_polyline(points, Color(edge, edge.a * alpha * 0.8), maxf(radius * 0.32, 2.5), true)
		canvas.draw_polyline(points, Color(fill, fill.a * alpha), maxf(radius * 0.16, 1.25), true)
		return
	canvas.draw_colored_polygon(points, Color(fill, fill.a * alpha))
	points.append(points[0])
	canvas.draw_polyline(points, Color(edge, edge.a * alpha), 1.0, true)
	if level >= 0:
		if font == null:
			font = ThemeDB.fallback_font
		var font_size := maxi(int(radius * 1.1), 6)
		var text := str(level + 1)
		var digit := colour(source, &"font_color", DIGIT)
		var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		var baseline := center.y + radius * 0.12 + (font.get_ascent(font_size) - font.get_descent(font_size)) * 0.5
		canvas.draw_string(font, Vector2(center.x - w * 0.5, baseline), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color(digit, digit.a * alpha))


func _draw() -> void:
	draw_star(self, size * 0.5, minf(size.x, size.y) * 0.5, 1.0, level, get_theme_default_font(), hollow)


# ---- Leader portraits: the level star in the corner; a leader on the way in black and white
# (times the theme's arriving_color) with a hollow star. Every view shows a portrait the same way
# and gives the turns on the way in its text.

const GREY_SHADER := """shader_type canvas_item;
uniform vec4 tint : source_color = vec4(1.0);
void fragment() {
	float g = dot(COLOR.rgb, vec3(0.299, 0.587, 0.114));
	COLOR = vec4(vec3(g) * tint.rgb, COLOR.a);
}
"""
static var _grey: Shader


## Marks `portrait` (a control showing a leader's picture) from `card` (a leader card: `level`,
## `arriving`): the level star `star_size` across in its corner (0: none), or, while the leader is
## on the way, grey with a hollow star. Called again, it replaces the marks it made; an empty card
## clears them.
static func decorate_portrait(portrait: CanvasItem, card: Dictionary, star_size := 18.0) -> void:
	for child in portrait.get_children():
		if child.name == &"LeaderStar":
			portrait.remove_child(child)
			child.queue_free()
	var arriving := int(card.get("arriving", 0))
	if card.is_empty():
		portrait.material = null
		return
	if arriving > 0:
		if _grey == null:
			_grey = Shader.new()
			_grey.code = GREY_SHADER
		var grey := ShaderMaterial.new()
		grey.shader = _grey
		portrait.material = grey
		_tint(portrait)
		# The theme reaches a portrait once its card joins a themed view, and changes with a
		# theme switch; deferred, as the signal comes before the control reads the new colours.
		if portrait is Control and not (portrait as Control).theme_changed.is_connected(_tint.bind(portrait)):
			(portrait as Control).theme_changed.connect(_tint.bind(portrait), CONNECT_DEFERRED)
		if portrait is Control and star_size > 0.0:
			add_to(portrait, star_size, 1.0, -1, true)
		return
	portrait.material = null
	if portrait is Control and star_size > 0.0:
		add_to(portrait, star_size, 1.0, int(card.get("level", 0)))


## Sets a greyed portrait's tint to its theme's arriving_color; leaves any other material alone,
## and a portrait freed before a deferred call.
static func _tint(portrait) -> void:
	if not is_instance_valid(portrait):
		return
	var grey := (portrait as CanvasItem).material as ShaderMaterial
	if grey != null and grey.shader == _grey:
		grey.set_shader_parameter(&"tint", colour(portrait as CanvasItem, &"arriving_color", ARRIVING))
