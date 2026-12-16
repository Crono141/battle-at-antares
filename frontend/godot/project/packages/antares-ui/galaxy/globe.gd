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
