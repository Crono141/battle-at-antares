extends Control
## A star system drawn small (WP3.7, the Leaders panel's top: the owner's "system view" of the
## system the leaders' cycler is at): the `system` query's orbit rings and planets in the legacy
## system box's coordinates, as the galaxy's orbit layer draws them (galaxy/orbits.gd), and the
## star in the middle. Clicks do nothing; hovering a planet shows a small card in the corner: its
## name, size and climate, population and minerals.

const BOX_CENTER := Vector2(173.0, 136.0)
const BOX_SIZE := Vector2(346.0, 272.0)
const PLANET_FPS := 8.0
## What the view fits (owner: closer than the whole box, whose corners are empty): the orbit rings
## (BUFFER0 0x4D+, 288x154 around the box's centre) and half the largest planet beyond them.
const CONTENT_SIZE := Vector2(320.0, 190.0)

var art: Node
var system := {}
var star := {} # the galaxy's star entry (its sprite)
var _time := 0.0
var _hovered := -1
var _card: Label
const Globe := preload("../galaxy/globe.gd")
const Orbits := preload("../galaxy/orbits.gd")
const STAR_SHADER := preload("../galaxy/star.gdshader")
## The rendered look (owner, 2026-12-17: every planet picture as the new globes): the orbits, the
## star and the planets as the galaxy's shaders, rebuilt when the system or the view's size changes.
var _bodies: Node2D
var _built_key := ""
var _system_key := "" # the system's part of the key, worked out once per system
var _retry_at := 0.0 # waiting for pictures: the next try (not every frame)


func _ready() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_PASS
	_card = Label.new()
	_card.theme_type_variation = &"Dim"
	_card.add_theme_font_size_override("font_size", 12)
	_card.position = Vector2(6, 4)
	_card.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	_card.add_theme_constant_override("outline_size", 4)
	add_child(_card)


func show_system(result: Dictionary, star_entry: Dictionary) -> void:
	system = result
	star = star_entry
	_system_key = "%s|%s" % [JSON.stringify(system.get("planets", [])).hash(), str(star.get("sprite", -1))]
	_hovered = -1
	_card.text = ""
	queue_redraw()


func _process(delta: float) -> void:
	if visible and not system.is_empty():
		_time += delta
		_build_bodies()
		queue_redraw()


func _rendered() -> bool:
	return Globe.rendered_look()


## The shader nodes for this system at this size; built again when either changes, and until every
## planet's colours have arrived.
func _build_bodies() -> void:
	var key := "%s|%s|%s" % [str(size), _system_key, _rendered()]
	if key == _built_key:
		return
	if _built_key == "" and _time < _retry_at:
		return # still waiting for pictures: a try every quarter second
	if _bodies != null:
		_bodies.queue_free()
		_bodies = null
	_built_key = key
	if not _rendered() or system.is_empty() or art == null:
		return
	_bodies = Node2D.new()
	add_child(_bodies)
	move_child(_bodies, 0) # under the hover card
	var k := _scale()
	var origin := _origin()
	var star_at := size * 0.5
	for planet: Dictionary in system.get("planets", []):
		var orbit := int(planet.get("orbit", -1))
		if orbit < 0 or orbit >= Orbits.ORBIT_RADII.size():
			continue
		var belt := int(planet.sprite) < 0
		var radii: Vector2 = Orbits.ORBIT_RADII[orbit] * k
		var ring := Node2D.new()
		ring.position = origin + Orbits.ORBIT_CENTER * k
		var m := ShaderMaterial.new()
		m.shader = Orbits.ORBIT_SHADER
		m.set_shader_parameter("radii", radii)
		m.set_shader_parameter("tint", Color(0.62, 0.56, 0.48) * 0.85 if belt else Color(0.4, 0.48, 1.0) * 0.6)
		m.set_shader_parameter("belt", belt)
		m.set_shader_parameter("line_width", 0.8 * k)
		m.set_shader_parameter("glow_width", 2.5 * k)
		m.set_shader_parameter("belt_width", 4.0 * k)
		m.set_shader_parameter("rock_size", 1.0 * k)
		m.set_shader_parameter("seed", fmod(float(int(planet.planet)) * 0.618034, 1.0))
		if not belt:
			var r := float(planet.dimension) * 0.5 * k
			var c := origin + (Vector2(float(planet.box_x), float(planet.box_y)) + Vector2.ONE * float(planet.dimension) * 0.5) * k
			m.set_shader_parameter("planet_at", c - ring.position)
			m.set_shader_parameter("planet_radius", r)
		ring.material = m
		var pad := Vector2.ONE * 10.0 * k
		ring.draw.connect(func(): ring.draw_rect(Rect2(-radii - pad, (radii + pad) * 2.0), Color.WHITE))
		_bodies.add_child(ring)
	var waiting := false
	if not star.is_empty():
		waiting = art.texture("BUFFER0.LBX", int(star.sprite)) == null or art.sprite("BUFFER0.LBX", int(star.sprite)).is_empty()
		var color := _star_color(int(star.sprite))
		var body := Node2D.new()
		var sm := ShaderMaterial.new()
		sm.shader = STAR_SHADER
		sm.set_shader_parameter("star_color", Vector3(color.r, color.g, color.b))
		sm.set_shader_parameter("core", 0.1)
		sm.set_shader_parameter("seed", 0.37)
		body.material = sm
		body.position = star_at
		var picture: Dictionary = art.sprite("BUFFER0.LBX", int(star.sprite))
		var half := (float((picture.size as Vector2).x) if not picture.is_empty() else 10.0) * 0.5
		body.scale = Vector2.ONE * half * k * 2.4 * 1.1 # the picture's size as _draw scales it, and its glow
		body.draw.connect(func(): body.draw_rect(Rect2(-1, -1, 2, 2), Color.WHITE))
		_bodies.add_child(body)
	for planet: Dictionary in system.get("planets", []):
		if int(planet.sprite) < 0:
			continue
		var climate := Globe.climate_of("BUFFER0.LBX", int(planet.sprite))
		var ramp: Array = Globe.picture_looks("BUFFER0.LBX/%d" % int(planet.sprite), art.texture("BUFFER0.LBX", int(planet.sprite)))[0]
		if ramp.is_empty():
			waiting = true
			continue
		var r := float(planet.dimension) * 0.5 * k
		var c := origin + (Vector2(float(planet.box_x), float(planet.box_y)) + Vector2.ONE * float(planet.dimension) * 0.5) * k
		var to_star := star_at - c
		var depth := to_star.y / Orbits.ORBIT_FLATTEN * sqrt(1.0 - Orbits.ORBIT_FLATTEN * Orbits.ORBIT_FLATTEN)
		var light := Vector3(to_star.x, to_star.y, depth).normalized()
		light.z += 0.45
		var id := int(planet.planet)
		var globe := Globe.make("Planet%d" % id, climate, ramp, light, fmod(float(id) * 0.7548777, 1.0),
			float(planet.get("first_frame", 0)) / Orbits.PICTURE_FRAMES * TAU, TAU / Orbits.TURN_SECONDS,
			(fmod(float(id) * 0.5698403, 1.0) - 0.5) * 0.7)
		globe.position = c
		globe.scale = Vector2.ONE * r * Globe.EXTENT
		_bodies.add_child(globe)
	if waiting:
		_built_key = "" # again soon, when the pictures have come
		_retry_at = _time + 0.25


## The star picture's hue at full strength (as the galaxy's stars take it).
func _star_color(entry: int) -> Color:
	var tex: Texture2D = art.texture("BUFFER0.LBX", entry)
	var image: Image = tex.get_image() if tex != null else null
	if image == null:
		return Color(1, 0.9, 0.6)
	if image.is_compressed():
		image.decompress()
	var sum := Vector3.ZERO
	var weight := 0.0
	for y in range(0, image.get_height(), maxi(1, image.get_height() / 48)):
		for x in range(0, image.get_width(), maxi(1, image.get_width() / 48)):
			var c := image.get_pixel(x, y)
			var w := c.a * c.get_luminance()
			sum += Vector3(c.r, c.g, c.b) * w
			weight += w
	if weight <= 0.0:
		return Color(1, 0.9, 0.6)
	var avg := sum / weight
	var color := Color(avg.x, avg.y, avg.z) / maxf(avg.x, maxf(avg.y, avg.z))
	color.s = minf(color.s * 1.4 + 0.05, 1.0)
	return color


func _scale() -> float:
	return minf(size.x / CONTENT_SIZE.x, size.y / CONTENT_SIZE.y)


func _origin() -> Vector2:
	return size * 0.5 - BOX_CENTER * _scale()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.55))
	if system.is_empty() or art == null:
		return
	var k := _scale()
	var origin := _origin()
	var ring_at := Vector2(float(system.get("ring_x", 0)), float(system.get("ring_y", 0)))
	var shaded := _bodies != null # the rendered look: rings, star and planets are its nodes
	for planet: Dictionary in system.get("planets", []):
		if shaded:
			break
		art.draw(self, "BUFFER0.LBX", int(planet.ring_sprite), int(planet.ring_frame), origin + ring_at * k, k)
	if not star.is_empty() and not shaded:
		var s: Dictionary = art.sprite("BUFFER0.LBX", int(star.sprite))
		if not s.is_empty():
			var star_k := k * 2.4 # the galaxy's star art is small beside the system box's planets
			art.draw(self, "BUFFER0.LBX", int(star.sprite), 0, size * 0.5 - Vector2(s.size) * 0.5 * star_k, star_k)
	for planet: Dictionary in system.get("planets", []):
		if int(planet.sprite) < 0:
			continue
		var at := origin + Vector2(float(planet.box_x), float(planet.box_y)) * k
		var sprite: Dictionary = art.sprite("BUFFER0.LBX", int(planet.sprite))
		var frames: int = (sprite.get("frames", []) as Array).size() if not sprite.is_empty() else 1
		if not shaded or _bodies.get_node_or_null("Planet%d" % int(planet.planet)) == null:
			art.draw(self, "BUFFER0.LBX", int(planet.sprite), (int(planet.first_frame) + int(_time * PLANET_FPS)) % maxi(frames, 1), at, k)
		var center := at + Vector2.ONE * float(planet.dimension) * 0.5 * k
		var radius := float(planet.dimension) * 0.5 * k + 2.0 * k
		var colony: Dictionary = planet.get("colony", {})
		if not colony.is_empty():
			var colors: Array = preload("../galaxy.gd").PLAYER_COLORS
			draw_arc(center, radius, 0.0, TAU, 32, colors[int(colony.color) % 8], 1.4, true)
		if int(planet.planet) == _hovered:
			draw_arc(center, radius + 2.0, 0.0, TAU, 32, Color(1, 1, 1, 0.7), 1.0, true)


func _gui_input(event: InputEvent) -> void:
	var motion := event as InputEventMouseMotion
	if motion == null or system.is_empty():
		return
	var k := _scale()
	var origin := _origin()
	var found := -1
	var found_planet := {}
	for planet: Dictionary in system.get("planets", []):
		if int(planet.sprite) < 0:
			continue
		var center := origin + (Vector2(float(planet.box_x), float(planet.box_y)) + Vector2.ONE * float(planet.dimension) * 0.5) * k
		if motion.position.distance_to(center) <= float(planet.dimension) * 0.5 * k + 4.0:
			found = int(planet.planet)
			found_planet = planet
	if found != _hovered:
		_hovered = found
		_card.text = _card_text(found_planet)
		queue_redraw()


## The hover card: name, size and climate, population of the most, minerals.
static func _card_text(planet: Dictionary) -> String:
	if planet.is_empty():
		return ""
	var lines: Array[String] = [String(planet.get("name", ""))]
	var kind := "%s %s" % [String(planet.get("size_name", "")), String(planet.get("climate_name", ""))]
	if kind.strip_edges() != "":
		lines.append(kind.strip_edges())
	var colony: Dictionary = planet.get("colony", {})
	if not colony.is_empty():
		lines.append("Pop %d / %d" % [int(colony.get("population", 0)), int(planet.get("max_population", 0))])
	elif int(planet.get("max_population", 0)) > 0:
		lines.append("Max pop %d" % int(planet.max_population))
	if String(planet.get("minerals_name", "")) != "":
		lines.append(String(planet.minerals_name))
	return "\n".join(lines)
