extends RefCounted
## Welded joints for the screen frame (owner, 2026-12-18, "3-way Junction example.png"): where a
## pocket's bar meets a frame bar, a T of two pipes of the bar's own width welded together: the
## arriving pipe mitred to a point on the through pipe's axis, and a flat chamfer filling each
## inner corner between the two, as in the owner's model.
##
## Nothing is turned or mirrored: each joint is made for its own orientation, its light taken from
## the frame art's cross-section of the very bars it joins (the frame lights its four sides
## differently), so its pipes carry on the bars' shading exactly and the chamfers, tilted between
## the two pipes, blend their light. Made once per theme and orientation from the frame's
## nine-slice texture.

## Draws the joint at `at` (the bars' meeting point) on `canvas` for the frame nine-slice `style`
## (bars `bar_center` from its edges, in canvas pixels). False if the frame has no bar art, for
## the caller's own joint.
static func draw(canvas: CanvasItem, style: StyleBox, bar_center: float, at: Vector2, through: int, stem: Vector2, stem_side: int) -> bool:
	# A nine-slice with art, its scale and slices (the Metal frame); a mod theme's other StyleBox
	# (a StyleBoxTexture has a texture but neither) keeps its joint picture.
	if style == null or not ("texture" in style and "scale" in style and "margins" in style) or style.get("texture") == null:
		return false
	var art_scale: float = style.get("scale")
	var joint := make(style.get("texture"), style.get("margins"), roundi(2.0 * bar_center / art_scale), through, stem, stem_side)
	if joint.is_empty():
		return false
	var tex: Texture2D = joint.texture
	var k: float = art_scale / float(joint.scale)
	canvas.draw_texture_rect(tex, Rect2(at - Vector2(joint.anchor) * k, Vector2(tex.get_size()) * k), false)
	return true


## Sides of the frame art, whose cross-sections light the pipes.
enum Side { LEFT, TOP, RIGHT, BOTTOM }

const DETAIL := 2 # joint pixels per frame-art pixel
const SUPER := 3 # samples per joint pixel, each way
const CHAMFER := 0.4 # how far the chamfers reach past the pipes' sides, in bar radii
const LIGHT := 1.1 # how strongly a chamfer's tilt toward or away from the key light shows
const KEY := Vector2(-0.6, -0.8) # the key light, from the upper left (the original art's)
const SEAM := 0.5 # the weld seams' half width, in frame-art pixels
const SEAM_SHADE := 0.72
const REACH := 2.0 # how far the joint runs along the through pipe each way, in bar radii

static var _cache := {}
static var _cache_owner := 0


## The joint where a bar arriving from `stem` (a unit direction, from the meeting point) meets the
## bar lit as frame side `through`; the arriving bar lit as frame side `stem_side`. `texture` is the
## frame's nine-slice, `margins` its slices (left, top, right, bottom), `bar` the bar's width in its
## pixels. Returns {texture, anchor (the meeting point in it, in its pixels), scale (its pixels per
## frame-art pixel)}, or {} if the frame has no art to light it from.
static func make(texture: Texture2D, margins: PackedInt32Array, bar: int, through: int, stem: Vector2, stem_side: int) -> Dictionary:
	if texture == null or bar < 2:
		return {}
	# One frame's joints at a time: a theme switch or rebuild makes a new texture, and the old
	# joints go with it.
	if _cache_owner != texture.get_instance_id():
		_cache.clear()
		_cache_owner = texture.get_instance_id()
	var key := "%d/%d/%s/%d" % [bar, through, stem.round(), stem_side]
	if _cache.has(key):
		return _cache[key]
	var art := texture.get_image()
	if art == null or art.is_empty():
		_cache[key] = {} # not asked again every redraw
		return {}
	if art.is_compressed():
		art.decompress()
	var made := _render(_profile(art, margins, bar, through), _profile(art, margins, bar, stem_side),
		through == Side.LEFT or through == Side.RIGHT, stem.round(), float(bar) * 0.5)
	_cache[key] = made
	return made


## A frame side's cross-section, in increasing screen coordinate (left to right, top to bottom):
## the side's bar averaged along the nine-slice's stretched middle, where the bars repeat.
static func _profile(art: Image, m: PackedInt32Array, bar: int, side: int) -> PackedColorArray:
	var w := art.get_width()
	var h := art.get_height()
	var out := PackedColorArray()
	var vertical := side == Side.LEFT or side == Side.RIGHT
	var along_from: int = m[1] + 1 if vertical else m[0] + 1
	var along_to: int = h - m[3] - 1 if vertical else w - m[2] - 1
	if along_to <= along_from:
		along_from = (h if vertical else w) / 2
		along_to = along_from + 1
	for i in bar:
		var across: int = i
		if side == Side.RIGHT:
			across = w - bar + i
		elif side == Side.BOTTOM:
			across = h - bar + i
		var sum := Color(0, 0, 0, 0)
		for a in range(along_from, along_to):
			sum += art.get_pixel(across, a) if vertical else art.get_pixel(a, across)
		out.append(sum / float(along_to - along_from))
	return out


## The joint drawn over the screen, in frame-art pixels from the meeting point: `u` out along the
## arriving pipe, `w` along the through pipe. The arriving pipe is mitred to a point on the through
## pipe's axis (its sides run from that point to where the chamfers end); each chamfer is a flat
## face from that point to the through pipe's side and the arriving pipe's side, CHAMFER radii past
## the corner both ways, lit by its tilt.
static func _render(through_light: PackedColorArray, stem_light: PackedColorArray, through_vertical: bool, stem: Vector2, r: float) -> Dictionary:
	var px := float(DETAIL * SUPER) # samples per frame-art pixel
	var along := r * REACH
	var lo := Vector2(-along, -along)
	var hi := Vector2(along, along)
	if stem.x > 0.5:
		lo.x = -r
	elif stem.x < -0.5:
		hi.x = r
	elif stem.y > 0.5:
		lo.y = -r
	else:
		hi.y = r
	var axis := Vector2(0.0, 1.0) if through_vertical else Vector2(1.0, 0.0) # the through pipe's
	var reach := r * (1.0 + CHAMFER) # where the mitre meets the arriving pipe's sides
	# A chamfer's face: from the through pipe's top over the meeting point (0, 0, r) to (r, reach, 0)
	# and (reach, r, 0) in (u, |w|, height); its normal, tilted out along u and |w|.
	var face := Vector3(r, r, r + reach).normalized()
	var size := Vector2i(ceili((hi.x - lo.x) * px), ceili((hi.y - lo.y) * px))
	var fine := Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
	for y in size.y:
		for x in size.x:
			var p := lo + (Vector2(x, y) + Vector2(0.5, 0.5)) / px
			var u := p.dot(stem)
			var w := p.dot(axis)
			var aw := absf(w)
			var colour := Color(0, 0, 0, 0)
			if u > 0.0 and aw < r and u * r >= aw * reach:
				colour = _sample(stem_light, w / r) # the arriving pipe, to its mitre
			elif u > 0.0 and _in_chamfer(u, aw, r, reach):
				var tilt := stem * face.x + axis * signf(w) * face.y
				colour = _shade(tilt, through_light, stem_light, through_vertical)
			elif absf(u) < r:
				var d1 := p.x if through_vertical else p.y
				colour = _sample(through_light, d1 / r) # the through pipe
			if colour.a > 0.0 and u > 0.0 and _on_seam(u, aw, r, reach):
				colour = Color(colour.r * SEAM_SHADE, colour.g * SEAM_SHADE, colour.b * SEAM_SHADE, colour.a)
			fine.set_pixel(x, y, colour)
	var image := _downsample(fine, SUPER)
	return {
		"texture": ImageTexture.create_from_image(image),
		"anchor": -lo * float(DETAIL),
		"scale": float(DETAIL),
	}


## Inside a chamfer's face: the triangle from the meeting point to (r, reach) on the through pipe's
## side and (reach, r) on the arriving pipe's, in (u, |w|).
static func _in_chamfer(u: float, aw: float, r: float, reach: float) -> bool:
	if u + aw > r + reach: # past the chamfer's outer edge
		return false
	return aw * r <= u * reach # short of the line from the meeting point to (r, reach)


## On a weld seam: the arriving pipe's mitre (the meeting point to (reach, r)) or a chamfer's
## inner edge (the meeting point to (r, reach)), in (u, |w|).
static func _on_seam(u: float, aw: float, r: float, reach: float) -> bool:
	var length := sqrt(r * r + reach * reach)
	if u + aw > r + reach + SEAM:
		return false
	return absf(u * r - aw * reach) / length <= SEAM or absf(aw * r - u * reach) / length <= SEAM


## A face's colour from its tilt (its normal's screen part, length up to 1): a pipe's cross-section
## maps its tilt to its light, so a face tilted across a horizontal pipe takes that pipe's light,
## across a vertical pipe the other's, and a face tilted between a blend of the two by direction.
static func _shade(tilt: Vector2, through_light: PackedColorArray, stem_light: PackedColorArray, through_vertical: bool) -> Color:
	var by_x := through_light if through_vertical else stem_light # lit by tilt in x
	var by_y := stem_light if through_vertical else through_light # lit by tilt in y
	var q := tilt.length()
	if q < 1e-4:
		return _sample(by_y, 0.0).lerp(_sample(by_x, 0.0), 0.5)
	var wx := tilt.x * tilt.x / (q * q)
	var colour := _sample(by_y, signf(tilt.y) * q).lerp(_sample(by_x, signf(tilt.x) * q), wx)
	# The bars are lit from the front, so their bands light both chamfers alike: a key light from
	# the upper left (the original art's) lights the face tilted toward it and shades the other.
	var lit := clampf(1.0 + LIGHT * tilt.dot(KEY), 0.4, 1.8)
	return Color(minf(colour.r * lit, 1.0), minf(colour.g * lit, 1.0), minf(colour.b * lit, 1.0), 1.0)


static func _sample(light: PackedColorArray, t: float) -> Color:
	var f := clampf((t + 1.0) * 0.5 * float(light.size()) - 0.5, 0.0, float(light.size() - 1))
	var i := floori(f)
	var j := mini(i + 1, light.size() - 1)
	var c := light[i].lerp(light[j], f - float(i))
	c.a = 1.0
	return c


static func _downsample(fine: Image, n: int) -> Image:
	var w := fine.get_width() / n
	var h := fine.get_height() / n
	var out := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			var sum := Color(0, 0, 0, 0)
			var alpha := 0.0
			for sy in n:
				for sx in n:
					var c := fine.get_pixel(x * n + sx, y * n + sy)
					sum += Color(c.r * c.a, c.g * c.a, c.b * c.a, 0.0)
					alpha += c.a
			if alpha <= 0.0:
				out.set_pixel(x, y, Color(0, 0, 0, 0))
			else:
				out.set_pixel(x, y, Color(sum.r / alpha, sum.g / alpha, sum.b / alpha, alpha / float(n * n)))
	return out
