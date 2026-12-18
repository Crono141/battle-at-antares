extends Node2D
## Stars and black holes. Classic look: the game's own pictures (BUFFER0.LBX, the closest zoom
## level's, so HD art stays sharp up close). Rendered look (owner, 2026-12-15, `galaxy.rendered`):
## stars are star.gdshader, one quad each, coloured from their own picture, and black holes are
## black_hole.gdshader (a lensed shadow and accretion disc). The system whose panel is open is ringed.

const BLACK_HOLE_FPS := 8.0
const STAR_SHADER := preload("star.gdshader")
const BLACK_HOLE_SHADER := preload("black_hole.gdshader")
## A rendered black hole's quad half-size per unit of `galaxy.star_size` (its disc and lensing).
const BLACK_HOLE_REACH := 0.95 # owner, 2026-12-15: about the original picture's size (1.25 much too large, 0.6 too small)
## The rendered star's quad half-size per unit of `galaxy.star_size` (the glow reaches past the
## picture's edge), and its disc's share of that.
const GLOW_REACH := 1.1
const CORE := 0.1 # owner, 2026-12-15: half the first draft's

@onready var galaxy: Node2D = get_parent()

var _time := 0.0
var _bodies := {} # star id -> Node2D drawing star.gdshader
var _body_keys := {} # star id -> what its body was made for (another game reuses the ids)
var _colors := {} # BUFFER0 entry -> Color, the picture's average hue


func _process(delta: float) -> void:
	_time += delta
	# Black holes animate; rendered stars follow the zoom (their size) and the system's fade.
	queue_redraw()
	_place_bodies()


func _draw() -> void:
	var px: float = galaxy.pixel()
	for star: Dictionary in galaxy.stars:
		var center := Vector2(float(star.x), float(star.y))
		var size: float = galaxy.star_size(star)
		var drawn := _bodies.has(int(star.id)) and (_bodies[int(star.id)] as Node2D).visible
		if not drawn:
			var frame := int(_time * BLACK_HOLE_FPS) if star.black_hole else 0
			var art_size := _art_size(star)
			if art_size > 0.0:
				var scale := size / art_size
				drawn = galaxy.art.draw(self, "BUFFER0.LBX", int(star.sprite), frame,
					center - Vector2(art_size, art_size) * 0.5 * scale, scale, _shade(star))
		if not drawn:
			# A stand-in until the picture arrives.
			draw_circle(center, size * 0.18, Color(1, 1, 1, 0.8))
		# An open system shows its orbits: no ring round its star too (owner).
		if int(star.id) == galaxy.selected and int(star.id) != galaxy.system_star:
			draw_arc(center, size * 0.62 + 3.0 * px, 0.0, TAU, 48, Color(1, 1, 1, 0.85), 1.5 * px, true)


## In a system the other stars fade back (owner, 2026-11-13: about 20%).
func _shade(star: Dictionary) -> Color:
	return Color(1, 1, 1, galaxy.others_alpha) if int(star.id) != galaxy.system_star else Color.WHITE


## The rendered stars: made once each, then moved, sized and faded every frame.
func _place_bodies() -> void:
	var wanted := {}
	if galaxy.rendered:
		for star: Dictionary in galaxy.stars:
			wanted[int(star.id)] = star
	for id: int in _bodies.keys():
		if not wanted.has(id) or _body_keys[id] != _key(wanted[id]):
			_bodies[id].queue_free()
			_bodies.erase(id)
			_body_keys.erase(id)
	for id: int in wanted:
		var star: Dictionary = wanted[id]
		var body: Node2D = _bodies.get(id)
		if body == null:
			if star.black_hole:
				body = _make_black_hole(id)
			else:
				var color := _color(int(star.sprite))
				if color.a == 0.0:
					continue # the picture isn't here yet: it draws meanwhile
				body = _make_body(color, id)
			add_child(body)
			_bodies[id] = body
			# Black holes draw after every star: Godot copies the screen once for the first
			# reader of hint_screen_texture, so a star drawn after that copy, inside a hole's
			# quad, would be painted over by the stale picture.
			for other: Node2D in _bodies.values():
				if other.name.begins_with("BlackHole"):
					move_child(other, -1)
			_body_keys[id] = _key(star)
		body.position = Vector2(float(star.x), float(star.y))
		body.scale = Vector2.ONE * galaxy.star_size(star) * (BLACK_HOLE_REACH if star.black_hole else GLOW_REACH)
		body.modulate = _shade(star)


func _key(star: Dictionary) -> String:
	return "%d:%s" % [int(star.sprite), star.black_hole]


func _make_body(color: Color, id: int) -> Node2D:
	var body := Node2D.new()
	body.name = "Star%d" % id
	var material := ShaderMaterial.new()
	material.shader = STAR_SHADER
	material.set_shader_parameter("star_color", Vector3(color.r, color.g, color.b))
	material.set_shader_parameter("core", CORE)
	material.set_shader_parameter("seed", fmod(float(id) * 0.6180339, 1.0))
	body.material = material
	body.draw.connect(func(): body.draw_rect(Rect2(-1.0, -1.0, 2.0, 2.0), Color.WHITE))
	return body


func _make_black_hole(id: int) -> Node2D:
	var body := Node2D.new()
	body.name = "BlackHole%d" % id
	var material := ShaderMaterial.new()
	material.shader = BLACK_HOLE_SHADER
	material.set_shader_parameter("seed", fmod(float(id) * 0.6180339, 1.0))
	body.material = material
	body.draw.connect(func(): body.draw_rect(Rect2(-1.0, -1.0, 2.0, 2.0), Color.WHITE))
	return body


## The picture's hue, brightened so its strongest channel is 1 (alpha 0 until it has arrived).
func _color(entry: int) -> Color:
	if _colors.has(entry):
		return _colors[entry]
	var tex: Texture2D = galaxy.art.texture("BUFFER0.LBX", entry)
	if tex == null:
		return Color(0, 0, 0, 0)
	var image := tex.get_image()
	if image == null:
		return Color(0, 0, 0, 0)
	if image.is_compressed():
		image.decompress()
	var sum := Vector3.ZERO
	var weight := 0.0
	var step := maxi(1, image.get_width() / 48)
	for y in range(0, image.get_height(), step):
		for x in range(0, image.get_width(), step):
			var c := image.get_pixel(x, y)
			# Bright, opaque pixels say most about the star's colour.
			var w := c.a * c.get_luminance()
			sum += Vector3(c.r, c.g, c.b) * w
			weight += w
	var color := Color(1, 0.9, 0.6)
	if weight > 0.0:
		var avg := sum / weight
		var top := maxf(avg.x, maxf(avg.y, avg.z))
		if top > 0.0:
			color = Color(avg.x / top, avg.y / top, avg.z / top)
			# Pictures average towards white: give the hue back (owner: "more concentrated").
			color.s = minf(color.s * 1.4 + 0.05, 1.0)
	_colors[entry] = color
	return color


## The picture's 1x size (its closest zoom level), which `galaxy.star_size` scales.
func _art_size(star: Dictionary) -> float:
	var sprite: Dictionary = galaxy.art.sprite("BUFFER0.LBX", int(star.sprite))
	return 0.0 if sprite.is_empty() else float(sprite.size.x)
