extends RefCounted
## A ship system as one row, alike wherever a ship's systems are listed (the ship card, the battle
## scan, the design panel): its glyph, the part (its name, or a control such as the design panel's
## drop-down) and its effective value at the right. Kinds: shield, armor, structure, computer, drive.


const ARC_LABELS := ["F", "R", "B", "L"]


## `part_font` 0 keeps the theme's size; `scale` sizes the rest (the ship card's smaller look).
static func make(kind: String, part: Variant, value: String, scale := 1.0, part_font := 0) -> HBoxContainer:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", roundi(6.0 * scale))
	line.custom_minimum_size.y = roundi(24.0 * scale)
	line.add_child(glyph(kind, roundi(20.0 * scale)))
	var shown: Control = part if part is Control else null
	if shown == null:
		var label := Label.new()
		label.text = String(part)
		label.clip_text = true
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		if part_font > 0:
			label.add_theme_font_size_override("font_size", part_font)
		shown = label
	shown.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(shown)
	var detail := Label.new()
	detail.theme_type_variation = &"Dim"
	detail.text = value
	detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	detail.add_theme_font_size_override("font_size", roundi(12.0 * scale))
	line.add_child(detail)
	return line


## Where a combat value comes from, one part a line ("Electronic Computer +25", "Darlok race -5"),
## from a query's `bonus_parts`; `stat` is "attack", "defense" or "evasion".
static func bonus_tip(parts: Array, stat: String) -> String:
	var lines: PackedStringArray = []
	for part: Dictionary in parts:
		if String(part.get("stat", "")) != stat:
			continue
		var value := int(part.get("value", 0))
		var shown := ("%+d%%" % value) if stat == "evasion" else ("%+d" % value)
		lines.append("%s  %s" % [String(part.get("name", "")), shown])
	return "\n".join(lines)


## A row's value with a tooltip (the row's other parts keep theirs).
static func tip_value(line: Control, tip: String) -> void:
	var detail := line.get_child(line.get_child_count() - 1) as Control
	if detail == null or tip == "":
		return
	detail.mouse_filter = Control.MOUSE_FILTER_PASS
	detail.tooltip_text = tip


## The system's glyph, drawn in the label colour.
static func glyph(kind: String, size := 20) -> Control:
	var g := Control.new()
	g.custom_minimum_size = Vector2(size, size)
	g.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	g.mouse_filter = Control.MOUSE_FILTER_IGNORE
	g.draw.connect(func(): _draw_glyph(g, kind))
	return g


static func _draw_glyph(g: Control, kind: String) -> void:
	var c := g.size / 2.0
	var r := minf(g.size.x, g.size.y) * 0.42
	var ink := g.get_theme_color("font_color", "Label")
	match kind:
		"shield": # a shield's outline
			var pts := PackedVector2Array([c + Vector2(-r, -r * 0.8), c + Vector2(0, -r), c + Vector2(r, -r * 0.8), c + Vector2(r, 0),
				c + Vector2(0, r), c + Vector2(-r, 0), c + Vector2(-r, -r * 0.8)])
			g.draw_polyline(pts, ink, 1.5, true)
		"armor": # stacked plates
			for k in 3:
				var y := c.y - r + k * r * 0.75
				g.draw_rect(Rect2(Vector2(c.x - r, y), Vector2(r * 2.0, r * 0.55)), ink, false, 1.5)
		"structure": # a girder
			g.draw_rect(Rect2(c - Vector2(r, r * 0.6), Vector2(r * 2.0, r * 1.2)), ink, false, 1.5)
			g.draw_line(c + Vector2(-r, -r * 0.6), c + Vector2(0, r * 0.6), ink, 1.5, true)
			g.draw_line(c + Vector2(0, r * 0.6), c + Vector2(r, -r * 0.6), ink, 1.5, true)
		"computer": # a chip with pins
			g.draw_rect(Rect2(c - Vector2(r * 0.6, r * 0.6), Vector2(r * 1.2, r * 1.2)), ink, false, 1.5)
			for k in [-0.3, 0.3]:
				for side in [-1.0, 1.0]:
					g.draw_line(c + Vector2(r * k, side * r * 0.6), c + Vector2(r * k, side * r), ink, 1.5)
					g.draw_line(c + Vector2(side * r * 0.6, r * k), c + Vector2(side * r, r * k), ink, 1.5)
		"drive": # an exhaust flame behind a nozzle
			g.draw_colored_polygon(PackedVector2Array([c + Vector2(-r, -r * 0.5), c + Vector2(0, -r * 0.5), c + Vector2(0, r * 0.5),
				c + Vector2(-r, r * 0.5)]), Color(ink, 0.25))
			g.draw_polyline(PackedVector2Array([c + Vector2(0, -r * 0.5), c + Vector2(r, 0), c + Vector2(0, r * 0.5)]), ink, 1.5, true)


## The shield's value out of battle: an arc's strength (each recharges to it every battle turn) and
## what a hit loses to it (the design panel's).
static func shield_value(strength: int, blocked: int) -> String:
	if strength <= 0 and blocked <= 0:
		return ""
	return "%d · blocks %d" % [strength, blocked]


## The shield's value in battle: each arc by the original's labels (front, right, back, left), their
## maximum and what a hit loses to it, or down (the generator out, or a nebula without Hard Shields).
## Empty for a ship without a shield.
static func battle_shield_value(arcs: Array, strength: int, blocked: int, shielded: bool) -> String:
	if not shielded:
		return ""
	if blocked <= 0:
		return "down"
	var parts := []
	for a in 4:
		parts.append("%s %d" % [ARC_LABELS[a], int(arcs[a]) if a < arcs.size() else 0])
	return "%s of %d · blocks %d" % [" · ".join(parts), strength, blocked]


## The drive's value out of battle: parsecs a turn in the galaxy and combat speed, each with the
## unit the game's text gives it (`parsecs_label`, `speed_label` of `source`, with a leading space).
static func drive_value(parsecs: int, speed: int, source: Dictionary) -> String:
	return "%d%s · %d%s" % [parsecs, _parsecs_unit(source), speed, _speed_unit(source)]


## The drive's value on the battle scan: combat speed first, then parsecs a turn (in the galaxy).
static func battle_drive_value(speed: int, parsecs: int, source: Dictionary) -> String:
	return "%d%s · %d%s" % [speed, _speed_unit(source), parsecs, _parsecs_unit(source)]


static func _parsecs_unit(source: Dictionary) -> String:
	return String(source.get("parsecs_label", " parsecs/turn"))


static func _speed_unit(source: Dictionary) -> String:
	return String(source.get("speed_label", " combat speed"))
