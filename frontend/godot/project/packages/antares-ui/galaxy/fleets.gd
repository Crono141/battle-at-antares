extends Node2D
## Fleets on the map (the `fleets` query): one icon per stack in its owner's colours, beside its
## star in the slot the legacy map gives it (the first empire right of the star, the second left,
## more below) or at its place in space; moving fleets the player can see draw a moving dashed line
## to their destination (green for the player's, red for others) and their ETA in turns. The
## fleet whose panel is open is framed, with the route preview to the hovered star (WP3.3c: green
## when the ships can go, red when something blocks them, as MAINSCR::Draw_ETA_Destination_Line).

const OWN_LINE := Color(0.35, 0.95, 0.35, 0.9)
const ENEMY_LINE := Color(1.0, 0.3, 0.25, 0.9)
## Icon widths at the legacy zoom levels, closest first (BUFFER0.LBX), by kind.
const ICON_WIDTHS := {
	"empire": [16.0, 12.0, 12.0, 11.0],
	"monster": [18.0, 14.0, 12.0, 11.0],
	"antaran": [16.0, 14.0, 9.0, 7.0],
}
const ETA_LEGACY_PIXELS := 6.0
const PREVIEW_OK := Color(0.35, 1.0, 0.35, 1.0)
const PREVIEW_BLOCKED := Color(1.0, 0.25, 0.2, 1.0)
const SELECTED_FRAME := Color(1.0, 1.0, 1.0, 0.9)
const Links := preload("links.gd")
const Marks := preload("marks.gd")
const Orbits := preload("orbits.gd")

@onready var galaxy: Node2D = get_parent()

var _time := 0.0


func _process(delta: float) -> void:
	_time += delta
	if galaxy.system_fleets_alpha > 0.0 and galaxy.system_fleets_alpha < 1.0:
		queue_redraw() # fading with the system's zoom
		return
	for fleet: Dictionary in galaxy.fleets:
		if fleet.line != "":
			queue_redraw()
			return


func _draw() -> void:
	var px: float = galaxy.pixel()
	var placed := []
	for fleet: Dictionary in galaxy.fleets:
		placed.append(_place(fleet))
	# Lines first, so icons sit on top of them.
	for i in galaxy.fleets.size():
		var fleet: Dictionary = galaxy.fleets[i]
		if fleet.line != "" and int(fleet.destination) >= 0 and galaxy.fleet_alpha(fleet) > 0.01:
			var rect: Rect2 = placed[i]
			Links.dashed_line(self, rect.get_center(), galaxy.star_position(int(fleet.destination)),
				OWN_LINE if fleet.line == "own" else ENEMY_LINE, px, _time)
	# An empire's fleets in the open system, its row hovered in the select-combat window: a glowing
	# ellipse in the owner's colour under each icon, as the planets' (owner, 2026-12-15; it was a
	# white frame). Drawn before the icons, so they sit on it.
	if galaxy.lit_owner >= 0:
		for i in galaxy.fleets.size():
			var lit: Dictionary = galaxy.fleets[i]
			if int(lit.owner) == galaxy.lit_owner and int(lit.get("star", -1)) == galaxy.system_star and galaxy.fleet_alpha(lit) > 0.01:
				var icon: Rect2 = placed[i]
				var base := Vector2(icon.get_center().x, icon.end.y - icon.size.y * 0.12)
				Marks.glow_ellipse(self, base, icon.size.x * 0.72, Orbits.ORBIT_FLATTEN, galaxy.player_color(int(lit.color)), 2.0 * px, px)
	for i in galaxy.fleets.size():
		var fleet: Dictionary = galaxy.fleets[i]
		if int(fleet.ship) != galaxy.selected_fleet or galaxy.fleet_alpha(fleet) <= 0.01:
			continue
		var rect: Rect2 = placed[i]
		# The open fleet: a glowing ellipse under its icon in its owner's colour, as the planets'
		# marks (owner, 2026-12-16: it was a white frame).
		var base := Vector2(rect.get_center().x, rect.end.y - rect.size.y * 0.12)
		Marks.glow_ellipse(self, base, rect.size.x * 0.75, Orbits.ORBIT_FLATTEN, galaxy.player_color(int(fleet.color)), 2.4 * px, px)
		var preview: Dictionary = galaxy.preview
		if not preview.is_empty() and preview.get("line", "") != "":
			draw_line(rect.get_center(), galaxy.star_position(int(preview.star)),
				PREVIEW_OK if preview.line == "ok" else PREVIEW_BLOCKED, 1.5 * px, true)
	var font := ThemeDB.fallback_font
	var font_size := int(round(ETA_LEGACY_PIXELS * galaxy.legacy_pixel()))
	for i in galaxy.fleets.size():
		var fleet: Dictionary = galaxy.fleets[i]
		var rect: Rect2 = placed[i]
		var scale := rect.size.x / _art_width(fleet)
		# (An open system's own fleets stay, owner 2026-11-19; fleet_alpha is 1 for them now.)
		var alpha: float = galaxy.fleet_alpha(fleet)
		if alpha <= 0.01:
			continue
		if not _draw_lead_ship(fleet, rect, alpha, px, font, font_size) and \
				not galaxy.art.draw(self, "BUFFER0.LBX", int(fleet.sprite), 0, rect.position, scale, Color(1, 1, 1, alpha)):
			draw_rect(rect, Color(galaxy.player_color(int(fleet.color)), alpha))
		if int(fleet.eta) >= 0:
			var text := "ETA %d" % int(fleet.eta)
			draw_set_transform(rect.end, 0.0, Vector2(px, px))
			var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
			draw_string_outline(font, Vector2(-width, font_size), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, 4, Color(0, 0, 0, 0.8))
			draw_string(font, Vector2(-width, font_size), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, galaxy.player_color(int(fleet.color)))
			draw_set_transform(Vector2.ZERO)


## An empire's fleet as its lead ship's picture (SHIPS.LBX, the `fleets` query's `picture`), fitted
## into the icon's rectangle, with its ship count on a badge in the owner's colour and a star when
## one of the player's leaders is aboard. False for fleets without a picture (monsters, Antarans);
## while the picture loads, nothing is drawn.
func _draw_lead_ship(fleet: Dictionary, rect: Rect2, alpha: float, px: float, font: Font, eta_size: int) -> bool:
	var entry := int(fleet.get("picture", -1))
	if entry < 0:
		return false
	var sprite: Dictionary = galaxy.art.sprite("SHIPS.LBX", entry)
	if sprite.is_empty():
		return true
	# Every picture shares one frame (52 x 48) with the hull drawn at its size inside, so the ship's
	# own bounds (the frame's drawn part) are fitted, making every fleet's icon the same size.
	var tex: Texture2D = sprite.frames[0]
	var origin: Vector2 = sprite.origins[0]
	var size := Vector2(tex.get_width(), tex.get_height()) / float(sprite.scale)
	var fit := minf(rect.size.x / size.x, rect.size.y / size.y)
	var top_left := rect.get_center() - (origin + size * 0.5) * fit
	galaxy.art.draw(self, "SHIPS.LBX", entry, 0, top_left, fit, Color(1, 1, 1, alpha))
	var badge_font := maxi(eta_size, 9)
	var h := badge_font + 4.0
	# The badge and star keep their screen size, so they show only once the icon is big enough on
	# screen not to be covered by them, fading in as it grows from twice to three times their height.
	var shown := clampf((rect.size.y / px / h - 2.0), 0.0, 1.0) * alpha
	if shown <= 0.01:
		return true
	var colour: Color = galaxy.player_color(int(fleet.color))
	draw_set_transform(rect.end, 0.0, Vector2(px, px))
	var text := str(int(fleet.ships))
	var text_w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, badge_font).x
	var badge := Rect2(Vector2(-maxf(text_w + 8.0, h) * 0.5, -h), Vector2(maxf(text_w + 8.0, h), h))
	_draw_pill(badge, Color(colour, shown))
	_draw_pill(badge.grow(-2.0), Color(0.04, 0.05, 0.08, 0.9 * shown))
	draw_string(font, Vector2(badge.position.x, badge.position.y + (h + font.get_ascent(badge_font) - font.get_descent(badge_font)) * 0.5),
		text, HORIZONTAL_ALIGNMENT_CENTER, badge.size.x, badge_font, Color(1, 1, 1, shown))
	if fleet.get("leader", false):
		draw_set_transform(rect.position, 0.0, Vector2(px, px))
		_draw_star(Vector2(0.0, 0.0), h * 0.55, shown)
	draw_set_transform(Vector2.ZERO)
	return true


## A rounded-end bar filling `rect`.
func _draw_pill(rect: Rect2, colour: Color) -> void:
	var r := rect.size.y * 0.5
	draw_circle(rect.position + Vector2(r, r), r, colour, true, -1.0, true)
	draw_circle(rect.end - Vector2(r, r), r, colour, true, -1.0, true)
	draw_rect(Rect2(rect.position + Vector2(r, 0.0), Vector2(maxf(rect.size.x - 2.0 * r, 0.0), rect.size.y)), colour)


## The leader-aboard star, five points around `center`.
func _draw_star(center: Vector2, radius: float, alpha: float) -> void:
	var points := PackedVector2Array()
	for k in 10:
		var r := radius if k % 2 == 0 else radius * 0.45
		var angle := -PI * 0.5 + k * PI / 5.0
		points.append(center + Vector2(cos(angle), sin(angle)) * r)
	draw_colored_polygon(points, Color(1.0, 0.84, 0.3, alpha))
	points.append(points[0])
	draw_polyline(points, Color(0.25, 0.16, 0.0, alpha), 1.0, true)


## The icon's rectangle in world units, for picking (galaxy.gd).
func icon_rect(fleet: Dictionary) -> Rect2:
	return _place(fleet)


## The icon's rectangle in world units (SHIPS::Get_XYs_For_Orbiting_Ships, simplified).
func _place(fleet: Dictionary) -> Rect2:
	var widths: Array = ICON_WIDTHS.get(fleet.kind, ICON_WIDTHS.empire)
	var width: float = galaxy.lod_size(widths)
	var art_w := _art_width(fleet)
	var height: float = width * _art_height(fleet) / art_w
	var star := int(fleet.star)
	if star < 0:
		return Rect2(Vector2(float(fleet.x), float(fleet.y)) - Vector2(width, height) * 0.5, Vector2(width, height))
	var center: Vector2 = galaxy.star_position(star)
	var half: float = galaxy.star_size(galaxy.stars[star]) * 0.5
	var top_left: Vector2
	match int(fleet.slot):
		0:
			top_left = center + Vector2(half - width * 0.5, -half)
		1:
			top_left = center + Vector2(-half - width * 0.5, -half)
		_:
			top_left = center + Vector2((int(fleet.slot) - 3) * width * 1.1 - width * 0.5, half - height * 0.5)
	return Rect2(top_left, Vector2(width, height))


func _art_width(fleet: Dictionary) -> float:
	var sprite: Dictionary = galaxy.art.sprite("BUFFER0.LBX", int(fleet.sprite))
	return float(ICON_WIDTHS.get(fleet.kind, ICON_WIDTHS.empire)[0]) if sprite.is_empty() else float(sprite.size.x)


func _art_height(fleet: Dictionary) -> float:
	var sprite: Dictionary = galaxy.art.sprite("BUFFER0.LBX", int(fleet.sprite))
	return _art_width(fleet) * 0.75 if sprite.is_empty() else float(sprite.size.y)
