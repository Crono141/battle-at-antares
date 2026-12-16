extends Node2D
## The open system's planets on the map (WP3.3f): the legacy system box's orbit rings and rotating
## planets (BUFFER0.LBX), laid out as the box lays them out, centred on the star at the galaxy's
## `system_scale` world units per box pixel. The galaxy fades this layer in when a system opens.
## The player's colonies get their owner's ring, the selected planet a white one.
## Rendered look (owner, 2026-12-15, `galaxy.rendered`): each planet is a lit, turning globe
## (planet.gdshader) in its own child node, under the star (OrbitsBack) on the far half of its
## orbit and over it on the near half, coloured from its own picture.

const PLANET_FPS := 8.0
const PLANET_SHADER := preload("planet.gdshader")
## The rotating pictures' frames per turn, and how long a rendered globe takes to turn once.
const PICTURE_FRAMES := 39.0
const TURN_SECONDS := 30.0
## The rendered globe's quad half-size over its radius (planet.gdshader's `extent`).
const EXTENT := 1.12
## The box's orbits are circles seen from above at a slant: their height over their width.
const ORBIT_FLATTEN := 154.0 / 288.0
## The box's sun centre in its picture's pixels (the rings are centred on it; sys.cpp).
const BOX_CENTER := Vector2(173.0, 136.0)

var _time := 0.0
var _bodies := {} # planet id -> Node2D drawing planet.gdshader
var _bodies_for := "" # the system and planets the bodies were made for (`_system_key`)
var _ramps := {} # BUFFER0 entry -> Array of 4 Colors, the picture's colours dark to light

@onready var galaxy: Node2D = get_parent()
@onready var back_layer: Node2D = get_parent().get_node("OrbitsBack")


func _process(delta: float) -> void:
	if not galaxy.system.is_empty() and modulate.a > 0.0:
		_time += delta
		queue_redraw()
	_place_bodies()


func _draw() -> void:
	draw_layer(self, false)


## Draws one of the system's two layers on `canvas` (owner, 2026-11-14: a planet behind the star
## was drawn over it): the back layer (orbits_back.gd, under the stars) has the rings and the
## planets on the far half of their orbits (above the star's centre), this node the near ones.
func draw_layer(canvas: CanvasItem, back: bool) -> void:
	var system: Dictionary = galaxy.system
	if system.is_empty() or galaxy.art == null or system.get("view", "full") != "full":
		return
	var k: float = galaxy.system_scale
	var star: Vector2 = galaxy.star_position(galaxy.system_star)
	var origin: Vector2 = star - BOX_CENTER * k
	var ring_at := Vector2(float(system.ring_x), float(system.ring_y))
	if back:
		for planet: Dictionary in system.planets:
			galaxy.art.draw(canvas, "BUFFER0.LBX", int(planet.ring_sprite), int(planet.ring_frame), origin + ring_at * k, k)
	for planet: Dictionary in system.planets:
		if int(planet.sprite) < 0:
			continue # asteroids: their belt is the ring
		var at := origin + Vector2(float(planet.box_x), float(planet.box_y)) * k
		var center := at + Vector2.ONE * float(planet.dimension) * 0.5 * k
		if (center.y < star.y) != back:
			continue
		# The planet's mark (owner, 2026-12-15): a glowing ellipse round its base, flattened as the
		# orbits are, drawn first so the planet hides its far half. Only on the planet hovered (on
		# the map or in the system pane's list) or selected; in its owner's colour when it is a
		# colony (outposts thinner), white otherwise; the selected one stronger.
		var radius := float(planet.dimension) * 0.5 * k
		var base := center + Vector2(0.0, radius * 0.75)
		var colony: Dictionary = planet.get("colony", {})
		var selected: bool = int(planet.planet) == galaxy.selected_planet
		if selected or int(planet.planet) == galaxy.hovered_planet:
			var color: Color = Color(1, 1, 1, 0.9) if colony.is_empty() else galaxy.player_color(int(colony.color))
			var width := (1.6 if selected else 1.1) * k
			if not colony.is_empty() and colony.outpost:
				width *= 0.7
			if not selected:
				color.a *= 0.75
			_glow_ellipse(canvas, base, radius * (1.55 if selected else 1.45), color, width, k)
		if not _bodies.has(int(planet.planet)): # a rendered globe is a child node
			var sprite: Dictionary = galaxy.art.sprite("BUFFER0.LBX", int(planet.sprite))
			var frames: int = 1 if sprite.is_empty() else sprite.frames.size()
			var frame := (int(planet.first_frame) + int(_time * PLANET_FPS)) % maxi(frames, 1)
			galaxy.art.draw(canvas, "BUFFER0.LBX", int(planet.sprite), frame, at, k)


## A glowing ellipse `half_width` wide each side of `center`, as flat as the orbits: a soft wide
## glow, a narrower one and a crisp line.
func _glow_ellipse(canvas: CanvasItem, center: Vector2, half_width: float, color: Color, width: float, k: float) -> void:
	var points := PackedVector2Array()
	for i in 65:
		var a := TAU * float(i) / 64.0
		points.append(center + Vector2(cos(a) * half_width, sin(a) * half_width * ORBIT_FLATTEN))
	for glow: Array in [[width + 5.0 * k, 0.1], [width + 2.5 * k, 0.22]]:
		canvas.draw_polyline(points, Color(color.r, color.g, color.b, color.a * float(glow[1])), float(glow[0]), true)
	canvas.draw_polyline(points, color, width, true)


## The planet under a world point, or -1.
func pick(world: Vector2) -> int:
	var system: Dictionary = galaxy.system
	if system.is_empty() or modulate.a < 0.5 or system.get("view", "full") != "full":
		return -1
	var k: float = galaxy.system_scale
	var origin: Vector2 = galaxy.star_position(galaxy.system_star) - BOX_CENTER * k
	for planet: Dictionary in system.planets:
		if int(planet.sprite) < 0:
			continue
		var center := origin + (Vector2(float(planet.box_x), float(planet.box_y)) + Vector2.ONE * float(planet.dimension) * 0.5) * k
		if world.distance_to(center) <= float(planet.dimension) * 0.5 * k + 3.0 * k:
			return int(planet.planet)
	return -1


## A planet's centre in world units (the smoke's map clicks), or Vector2.INF.
func center_of(planet_id: int) -> Vector2:
	var system: Dictionary = galaxy.system
	if system.is_empty():
		return Vector2.INF
	var k: float = galaxy.system_scale
	var origin: Vector2 = galaxy.star_position(galaxy.system_star) - BOX_CENTER * k
	for planet: Dictionary in system.planets:
		if int(planet.planet) == planet_id and int(planet.sprite) >= 0:
			return origin + (Vector2(float(planet.box_x), float(planet.box_y)) + Vector2.ONE * float(planet.dimension) * 0.5) * k
	return Vector2.INF


## The rendered globes: made when a system opens (each once its picture's colours are known),
## dropped when it closes or the look goes back to the pictures.
func _place_bodies() -> void:
	var system: Dictionary = galaxy.system
	var wanted: bool = galaxy.rendered and not system.is_empty() and system.get("view", "full") == "full"
	# The `system` answer is asked again as the game changes (a colony founded): the globes stay
	# unless the planets themselves changed.
	var key := _system_key(system) if wanted else ""
	if key != _bodies_for:
		for body: Node2D in _bodies.values():
			body.queue_free()
		_bodies.clear()
		_bodies_for = key
	if not wanted:
		return
	var k: float = galaxy.system_scale
	var star: Vector2 = galaxy.star_position(galaxy.system_star)
	var origin: Vector2 = star - BOX_CENTER * k
	for planet: Dictionary in system.planets:
		var id := int(planet.planet)
		if int(planet.sprite) < 0 or _bodies.has(id):
			continue
		var ramp := _ramp(int(planet.sprite))
		if ramp.is_empty():
			continue # the picture draws until its colours are known
		var radius := float(planet.dimension) * 0.5 * k
		var center := origin + Vector2(float(planet.box_x), float(planet.box_y)) * k + Vector2.ONE * radius
		var body := _make_body(planet, ramp, center, star)
		body.position = center
		body.scale = Vector2.ONE * radius * EXTENT
		(back_layer if center.y < star.y else self).add_child(body)
		_bodies[id] = body
		queue_redraw()
		back_layer.queue_redraw()


func _system_key(system: Dictionary) -> String:
	var parts := [str(galaxy.system_star), str(galaxy.system_scale)]
	for planet: Dictionary in system.planets:
		parts.append("%d:%d:%d:%d:%d" % [int(planet.planet), int(planet.sprite), int(planet.get("climate", 0)), int(planet.box_x), int(planet.box_y)])
	return ",".join(parts)


func _make_body(planet: Dictionary, ramp: Array, center: Vector2, star: Vector2) -> Node2D:
	var id := int(planet.planet)
	var body := Node2D.new()
	body.name = "Planet%d" % id
	var material := ShaderMaterial.new()
	material.shader = PLANET_SHADER
	material.set_shader_parameter("climate", 10 if String(planet.get("type", "")) == "gas_giant" else int(planet.get("climate", 8)))
	for i in 4:
		material.set_shader_parameter("ramp%d" % i, ramp[i])
	# The star seen from the planet: across the screen as drawn, and in depth from where the
	# planet is on its slanted orbit (the near half has the star behind it, the far half in front).
	var to_star := star - center
	var depth := to_star.y / ORBIT_FLATTEN * sqrt(1.0 - ORBIT_FLATTEN * ORBIT_FLATTEN)
	var light := Vector3(to_star.x, to_star.y, depth).normalized()
	light.z += 0.45 # some of the light reaches round, so a near planet is not just a sliver
	material.set_shader_parameter("light_dir", light.normalized())
	material.set_shader_parameter("seed", fmod(float(id) * 0.7548777, 1.0))
	material.set_shader_parameter("spin_phase", float(planet.get("first_frame", 0)) / PICTURE_FRAMES * TAU)
	material.set_shader_parameter("spin_speed", TAU / TURN_SECONDS)
	material.set_shader_parameter("tilt", (fmod(float(id) * 0.5698403, 1.0) - 0.5) * 0.7)
	material.set_shader_parameter("extent", EXTENT)
	body.material = material
	body.draw.connect(func(): body.draw_rect(Rect2(-1.0, -1.0, 2.0, 2.0), Color.WHITE))
	return body


## The picture's colours, dark to light: its opaque pixels sorted by brightness and averaged in
## quarters (the dark outline left out). Empty until the picture has arrived.
func _ramp(entry: int) -> Array:
	if _ramps.has(entry):
		return _ramps[entry]
	var tex: Texture2D = galaxy.art.texture("BUFFER0.LBX", entry)
	var image: Image = tex.get_image() if tex != null else null
	if image == null:
		return []
	if image.is_compressed():
		image.decompress()
	var pixels: Array[Color] = []
	var w := image.get_width()
	var h := image.get_height()
	var step := maxi(1, w / 64)
	var mid := Vector2(w, h) * 0.5
	for y in range(0, h, step):
		for x in range(0, w, step):
			var c := image.get_pixel(x, y)
			if c.a < 0.5 or c.get_luminance() < 0.04 or Vector2(x, y).distance_to(mid) > minf(w, h) * 0.45:
				continue
			pixels.append(c)
	if pixels.size() < 8:
		return []
	pixels.sort_custom(func(a: Color, b: Color): return a.get_luminance() < b.get_luminance())
	var ramp := []
	for q in 4:
		var from := pixels.size() * q / 4
		var to := maxi(from + 1, pixels.size() * (q + 1) / 4)
		var sum := Color(0, 0, 0, 0)
		for i in range(from, to):
			sum += pixels[i]
		var c := sum / float(to - from)
		c.a = 1.0
		ramp.append(c)
	_ramps[entry] = ramp
	return ramp
