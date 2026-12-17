extends RefCounted
## Rendered planets (planet.gdshader), shared by the galaxy's systems (orbits.gd) and the battle
## (combat_view.gd; owner, 2026-12-15: "we should use the new ones if we can here").

const PLANET_SHADER := preload("planet.gdshader")
## The globe quad's half-size over its radius (planet.gdshader's `extent`).
const EXTENT := 1.12


## A picture's colours, dark to light: its opaque pixels sorted by brightness and averaged in
## quarters (the dark outline and the rim left out). Empty until the picture has arrived.
static func colour_ramp(tex: Texture2D) -> Array:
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
	return ramp


## A node drawing one globe: a quad from -1 to 1 (scale it to the radius times EXTENT).
## `climate` 0-9, or 10 for a gas giant; `light` towards the light in screen axes (y down, z out).
static func make(name: String, climate: int, ramp: Array, light: Vector3, seed: float, spin_phase: float,
		spin_speed: float, tilt: float) -> Node2D:
	var body := Node2D.new()
	body.name = name
	var material := ShaderMaterial.new()
	material.shader = PLANET_SHADER
	material.set_shader_parameter("climate", climate)
	for i in 4:
		material.set_shader_parameter("ramp%d" % i, ramp[i])
	material.set_shader_parameter("light_dir", light.normalized())
	material.set_shader_parameter("seed", seed)
	material.set_shader_parameter("spin_phase", spin_phase)
	material.set_shader_parameter("spin_speed", spin_speed)
	material.set_shader_parameter("tilt", tilt)
	material.set_shader_parameter("extent", EXTENT)
	body.material = material
	body.draw.connect(func(): body.draw_rect(Rect2(-1.0, -1.0, 2.0, 2.0), Color.WHITE))
	return body


# ---- Planet pictures in the interface (owner, 2026-12-17: "anywhere an old planet graphic was
# used we need to swap in our new ones") ----

## The galaxy look ([galaxy] rendered): read once, then kept by the Options switch (frontend.gd
## sets it and re-dresses every rect in GROUP).
static var rendered := true
static var _rendered_read := false
const GROUP := &"globe_rects"
const PLANET_SIZES := 5 # PLANET_SIZE_COUNT
const CLIMATES := 10
const UI_LIGHT := Vector3(-0.6, -0.45, 0.65)


static func rendered_look() -> bool:
	if not _rendered_read:
		_rendered_read = true
		rendered = bool(preload("../themes.gd").saved_value("galaxy", "rendered", true))
	return rendered


static func set_rendered(on: bool) -> void:
	_rendered_read = true
	rendered = on


## The climate a planet picture shows (0-9, 10 a gas giant), or -1 for any other picture:
## BUFFER0's system-box planets (0x5C + climate * sizes + size, the gas giant after), the battle's
## CMBTPLNT (size + climate * 6), the Planets screen's PLNTSUM (26 + climate * sizes + size) and
## the system pane's COLSYSDI (11 + climate * sizes + size, the gas giant 0x3E; owner, 2026-12-17:
## its old pictures looked bad beside the map's globes).
static func climate_of(lbx: String, entry: int) -> int:
	match lbx.to_upper():
		"BUFFER0.LBX":
			var e := entry - 0x5C
			if e >= 0 and e < CLIMATES * PLANET_SIZES:
				return e / PLANET_SIZES
			if e == CLIMATES * PLANET_SIZES:
				return 10
		"CMBTPLNT.LBX":
			if entry >= 0 and entry < CLIMATES * 6:
				return entry / 6
		"PLNTSUM.LBX":
			var e := entry - 26
			if e >= 0 and e < CLIMATES * PLANET_SIZES:
				return e / PLANET_SIZES
		"COLSYSDI.LBX": # the system pane's and the planet card's (11 + climate * sizes + size)
			var e := entry - 11
			if e >= 0 and e < CLIMATES * PLANET_SIZES:
				return e / PLANET_SIZES
			if entry == 0x3E:
				return 10
	return -1


## The planet's disc in a picture, as a part of it (0..1): its opaque pixels' bounds.
static func disc_of(tex: Texture2D) -> Rect2:
	var image: Image = tex.get_image() if tex != null else null
	if image == null:
		return Rect2(0, 0, 1, 1)
	if image.is_compressed():
		image.decompress()
	var used := image.get_used_rect()
	if not used.has_area():
		return Rect2(0, 0, 1, 1)
	var size := Vector2(image.get_size())
	return Rect2(Vector2(used.position) / size, Vector2(used.size) / size)


## Puts the rendered globe over `rect` when it shows a planet picture and the look is Rendered,
## the picture hidden (kept for the rect's size); takes it off otherwise. Call it whenever the
## rect's picture changes; it follows the rect's size by itself.
static func dress(rect: TextureRect, lbx: String, entry: int) -> void:
	var climate := climate_of(lbx, entry)
	var globe: Node2D = rect.get_node_or_null("Globe")
	var key := "%s/%d" % [lbx.to_upper(), entry]
	if climate >= 0:
		rect.set_meta("globe_src", [lbx, entry])
		if not rect.is_in_group(GROUP):
			rect.add_to_group(GROUP)
	elif rect.is_in_group(GROUP):
		# Not a planet any more: the look switch must not dress it from its old picture.
		rect.remove_meta("globe_src")
		rect.remove_from_group(GROUP)
	if globe != null and (climate < 0 or not rendered_look() or String(globe.get_meta("key", "")) != key):
		rect.remove_child(globe)
		globe.queue_free()
		globe = null
	if climate < 0 or not rendered_look() or rect.texture == null:
		rect.self_modulate.a = 1.0
		return
	var looks := picture_looks(key, rect.texture)
	if (looks[0] as Array).is_empty():
		if globe == null:
			rect.self_modulate.a = 1.0
			return # dressed again when its art comes
	if globe == null:
		globe = make("Globe", climate, looks[0], UI_LIGHT, fmod(float(entry) * 0.7548777, 1.0), 0.0, TAU / 60.0, 0.25)
		globe.set_meta("key", key)
		rect.add_child(globe)
		rect.move_child(globe, 0)
		if not rect.has_meta("globe_follows"):
			rect.set_meta("globe_follows", true)
			rect.resized.connect(func(): place(rect))
	globe.set_meta("disc", looks[1]) # the current picture's (HD art may frame it differently)
	place(rect)
	rect.self_modulate.a = 0.0


## A picture's colour ramp and disc, decoded once per texture (a list of planets rebuilt asks for
## the same few pictures again and again).
static var _looks := {}


static func picture_looks(key: String, tex: Texture2D) -> Array:
	var rid := tex.get_rid() if tex != null else RID()
	var cached: Array = _looks.get(key, [])
	if not cached.is_empty() and cached[2] == rid:
		return cached
	var ramp := colour_ramp(tex)
	var looks := [ramp, disc_of(tex), rid]
	if not ramp.is_empty():
		_looks[key] = looks
	return looks


## The globe over where the rect draws its picture's disc (KEEP_ASPECT_CENTERED, or stretched).
static func place(rect: TextureRect) -> void:
	var globe: Node2D = rect.get_node_or_null("Globe")
	if globe == null or rect.texture == null:
		return
	var tex_size := rect.texture.get_size()
	var k := minf(rect.size.x / tex_size.x, rect.size.y / tex_size.y)
	var offset := (rect.size - tex_size * k) * 0.5
	var ks := Vector2(k, k)
	if rect.stretch_mode == TextureRect.STRETCH_SCALE:
		ks = rect.size / tex_size
		offset = Vector2.ZERO
	var disc: Rect2 = globe.get_meta("disc", Rect2(0, 0, 1, 1))
	globe.position = offset + (disc.position + disc.size * 0.5) * tex_size * ks
	globe.scale = Vector2.ONE * disc.size.x * tex_size.x * minf(ks.x, ks.y) * 0.5 * EXTENT


## Every dressed rect again (the look switched).
static func redress_all(tree: SceneTree) -> void:
	for node in tree.get_nodes_in_group(GROUP):
		var src: Array = node.get_meta("globe_src", [])
		if node is TextureRect and src.size() == 2:
			dress(node, String(src[0]), int(src[1]))
