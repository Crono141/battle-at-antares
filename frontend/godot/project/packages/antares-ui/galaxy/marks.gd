extends RefCounted
## Marks on the galaxy map: a glowing ellipse round something's base, as flat as the system box's
## orbits (owner, 2026-12-15: the planet selector, then the fleets lit from the battle question).


## An ellipse `half_width` each side of `center` and `flatten` times as tall: a soft wide glow, a
## narrower one and a crisp line `width` wide; `unit` sizes the glow (a box pixel or a screen pixel
## in map units).
static func glow_ellipse(canvas: CanvasItem, center: Vector2, half_width: float, flatten: float, color: Color, width: float, unit: float) -> void:
	var points := PackedVector2Array()
	for i in 65:
		var a := TAU * float(i) / 64.0
		points.append(center + Vector2(cos(a) * half_width, sin(a) * half_width * flatten))
	for glow: Array in [[width + 5.0 * unit, 0.1], [width + 2.5 * unit, 0.22]]:
		canvas.draw_polyline(points, Color(color.r, color.g, color.b, color.a * float(glow[1])), float(glow[0]), true)
	canvas.draw_polyline(points, color, width, true)
