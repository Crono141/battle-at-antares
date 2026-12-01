extends SubViewportContainer
## The animated title (WP3.13f): the station and fighters in 3D behind the title's frame, from
## title/scene/ (Moo2Mods work/title-art/station/godot_export.py):
##   station.glb  nodes "Turning" (ring, arms, platforms, buttresses: turns about its local Y),
##                "Static" (the rest of the station), "Fighter1", "Fighter2"
##   scene.json   the title camera, the lights (Blender's, with their light linking as groups), the
##                ambient, the sky image's projection
##   sky.png      the sky (stars and nebula) through the title camera with a margin
##   static.png   the static station's lighting, baked by Cycles from the title view (bake_static.py)
##   Both are 8-bit with y = (x/(1+x))^(1/2.2) of the scene-linear value x (unpack() below).
##
## Colour (measured 2026-11-28, see STATUS WP3.13f): Compatibility decodes every colour a shader
## hands it with a polynomial sRGB curve, so a linear value is passed through its inverse (inv()
## below); AgX with contrast 1.5 then matches Blender's AgX "Medium High Contrast".
##
## The camera keeps the backdrop's height: the window's height is the backdrop's 2160 rows, wider
## windows show more of the sky's margin at the sides (lobby.gd picture_rect fits the still the
## same way).

const TURN_PERIOD := 60.0 # seconds for one turn of the ring (1 RPM; the loop is 60 s)
const LAYER_STATION := 1
const LAYER_FIGHTERS := 2
const LAYER_BAKED := 3 # the static station: its light is baked; only the extra lights reach it
const LAYER_MASK := 4 # the shadow mask's own scene (only its camera sees this layer, lights included)

var viewport: SubViewport
var camera: Camera3D
var turning: Node3D
var frozen := false # true: time stays at `loop_time` (checks against the still)
var loop_time := 0.0
var _info := {}
var _turn_base := Basis()


## True when the scene's files are there.
static func available(dir: String) -> bool:
	return FileAccess.file_exists(dir + "/scene.json") and (ResourceLoader.exists(dir + "/station.glb") or FileAccess.file_exists(dir + "/station.glb"))


func setup(dir: String) -> bool:
	var text := FileAccess.get_file_as_string(dir + "/scene.json")
	var parsed: Variant = JSON.parse_string(text)
	if not parsed is Dictionary:
		return false
	_info = parsed
	stretch = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	viewport = SubViewport.new()
	viewport.own_world_3d = true
	viewport.msaa_3d = Viewport.MSAA_4X
	add_child(viewport)
	var model := _load_glb(dir + "/station.glb")
	if model == null:
		return false
	viewport.add_child(model)
	turning = model.find_child("Turning", true, false) as Node3D
	if turning != null:
		_turn_base = turning.basis
	for fighter in ["Fighter1", "Fighter2"]:
		var node := model.find_child(fighter, true, false)
		if node != null:
			_set_layer(node, LAYER_FIGHTERS)
	_build_camera()
	_build_environment(dir)
	_build_lights()
	_build_pbr(dir, model)
	_build_beacons(model)
	_build_flights(model)
	_build_sound(dir)
	_build_jets(model)
	_build_baked(dir, model) # after the flights and jets: the shadow mask copies the moving parts
	return true


func _load_glb(path: String) -> Node3D:
	if ResourceLoader.exists(path):
		var scene := load(path) as PackedScene
		return scene.instantiate() as Node3D if scene != null else null
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(path, state) != OK:
		return null
	return doc.generate_scene(state) as Node3D


func _set_layer(node: Node, layer: int) -> void:
	if node is VisualInstance3D:
		(node as VisualInstance3D).layers = 1 << (layer - 1)
	for child in node.get_children():
		_set_layer(child, layer)


static func _vec(a: Array) -> Vector3:
	return Vector3(a[0], a[1], a[2])


func _build_camera() -> void:
	var cam: Dictionary = _info.camera
	camera = Camera3D.new()
	var b: Array = cam.basis
	camera.transform = Transform3D(Basis(_vec(b[0]), _vec(b[1]), _vec(b[2])), _vec(cam.origin))
	# Frustum mode: `size` is the near plane's height (keep height), the offset is the lens shift.
	camera.projection = Camera3D.PROJECTION_FRUSTUM
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	camera.near = 0.02
	camera.far = 200.0
	var f: float = cam.focal_px
	camera.size = camera.near * float(cam.height) / f
	camera.frustum_offset = Vector2(cam.shift_px[0], cam.shift_px[1]) * camera.near / f
	camera.current = true
	viewport.add_child(camera)


const INV_DECODE := """
float dec(float c) { return c * (c * (c * 0.305306 + 0.682171) + 0.012523); }
float inv(float x) {
	float c = pow(max(x, 0.0), 1.0 / 2.2);
	for (int i = 0; i < 6; i++) {
		c -= (dec(c) - x) / (0.915918 * c * c + 1.364342 * c + 0.012523);
	}
	return max(c, 0.0);
}
vec3 inv3(vec3 v) { return vec3(inv(v.r), inv(v.g), inv(v.b)); }
vec3 unpack(vec3 y) { vec3 t = pow(y, vec3(2.2)); return t / max(vec3(1.0) - t, vec3(1e-3)); }
"""


func _build_environment(dir: String) -> void:
	var env := Environment.new()
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_agx_contrast = 1.5
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	var amb: Array = _info.get("ambient", [0.19, 0.19, 0.2])
	env.ambient_light_color = Color(amb[0], amb[1], amb[2])
	env.ambient_light_energy = 1.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.BLACK
	var sky_info: Variant = _info.get("sky")
	var tex := _load_texture(dir + "/" + str(sky_info.file)) if sky_info is Dictionary else null
	if tex != null:
		var shader := Shader.new()
		shader.code = "shader_type sky;\n" + INV_DECODE + """
uniform sampler2D sky_tex : filter_linear, repeat_disable;
uniform mat3 to_cam;
uniform vec2 image_size;
uniform float focal;
uniform vec2 shift;
void sky() {
	vec3 c = to_cam * EYEDIR;
	if (c.z >= -0.01) { COLOR = vec3(0.0); }
	else {
		vec2 p = image_size * 0.5 - shift + focal * c.xy / -c.z; // a lens shift moves the window, not the axis
		vec2 uv = vec2(p.x / image_size.x, 1.0 - p.y / image_size.y);
		COLOR = (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) ? vec3(0.0) : inv3(unpack(texture(sky_tex, uv).rgb));
	}
}
"""
		var material := ShaderMaterial.new()
		material.shader = shader
		material.set_shader_parameter("sky_tex", tex)
		material.set_shader_parameter("to_cam", camera.transform.basis.inverse())
		material.set_shader_parameter("image_size", Vector2(sky_info.width, sky_info.height))
		material.set_shader_parameter("focal", float(sky_info.focal_px))
		material.set_shader_parameter("shift", Vector2(sky_info.shift_px[0], sky_info.shift_px[1]))
		var sky := Sky.new()
		sky.sky_material = material
		sky.radiance_size = Sky.RADIANCE_SIZE_32
		env.sky = sky
		env.background_mode = Environment.BG_SKY
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	viewport.add_child(world_env)


func _load_texture(path: String, mipmaps := false) -> Texture2D:
	if ResourceLoader.exists(path):
		var imported := load(path) as Texture2D
		if imported != null:
			return imported
	if not FileAccess.file_exists(path): # not imported (a run from the sources): the file itself
		return null
	var image := Image.load_from_file(path)
	if image == null:
		return null
	if mipmaps:
		image.generate_mipmaps()
	return ImageTexture.create_from_image(image)


func _materials_named(root: Node, material: String) -> Array[MeshInstance3D]:
	var found: Array[MeshInstance3D] = []
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		var mat := mi.mesh.surface_get_material(0) if mi.mesh != null and mi.mesh.get_surface_count() > 0 else null
		if mat != null and mat.resource_name == material:
			found.append(mi)
	return found


## The static station: Cycles' light from the title view as emission, and its base colour lit by
## the lights Godot adds that Cycles didn't have (the engines, the turning buttress glows). The
## suns and the ambient don't reach it (layer LAYER_BAKED, ambient off): their light is baked.
func _build_baked(dir: String, model: Node) -> void:
	var info: Variant = _info.get("baked")
	if not info is Dictionary:
		return
	var tex := _load_texture(dir + "/" + str(info.texture), true)
	if tex == null:
		return
	var albedo := _load_texture(dir + "/" + str(info.albedo), true) if info.has("albedo") else null
	var direct: Dictionary = info.get("direct", {})
	var direct_tex: Array[Texture2D] = []
	for light_name: String in direct:
		var t := _load_texture(dir + "/" + str(direct[light_name]), true)
		if t != null:
			direct_tex.append(t)
	var shader := Shader.new()
	if albedo != null and direct_tex.size() == 2 and direct.size() == 2:
		# The two key suns' direct light is baked apart and added back where the shadow mask says
		# the sun gets through, so the moving parts' shadows fall on the baked station (owner,
		# 2026-11-30: the buttresses' baked shadows sat still on the neck while the blades turned).
		shader.code = "shader_type spatial;\nrender_mode ambient_light_disabled;\n" + INV_DECODE + """
uniform sampler2D baked : filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D albedo : filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D direct_r : filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D direct_g : filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D shadow_mask : filter_nearest, repeat_disable;
vec3 srgb_eotf(vec3 c) { return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c)); }
void fragment() {
	ALBEDO = texture(albedo, UV).rgb;
	ROUGHNESS = 0.55;
	METALLIC = 0.0;
	SPECULAR = 0.4;
	vec3 lit = srgb_eotf(texture(shadow_mask, SCREEN_UV).rgb); // r: the key sun gets through, g: the side
	EMISSION = inv3(unpack(texture(baked, UV).rgb) + unpack(texture(direct_r, UV).rgb) * lit.r
		+ unpack(texture(direct_g, UV).rgb) * lit.g);
}
"""
	elif albedo == null:
		shader.code = "shader_type spatial;\nrender_mode unshaded;\n" + INV_DECODE + """
uniform sampler2D baked : filter_linear_mipmap_anisotropic, repeat_disable;
void fragment() {
	ALBEDO = inv3(unpack(texture(baked, UV).rgb));
}
"""
	else:
		# ALBEDO is sRGB as stored: Compatibility's decode of the output makes it linear.
		shader.code = "shader_type spatial;\nrender_mode ambient_light_disabled;\n" + INV_DECODE + """
uniform sampler2D baked : filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D albedo : filter_linear_mipmap_anisotropic, repeat_disable;
void fragment() {
	ALBEDO = texture(albedo, UV).rgb;
	ROUGHNESS = 0.55;
	METALLIC = 0.0;
	SPECULAR = 0.4;
	EMISSION = inv3(unpack(texture(baked, UV).rgb));
}
"""
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("baked", tex)
	if albedo != null:
		material.set_shader_parameter("albedo", albedo)
	var statics := _materials_named(model, str(info.material))
	for mi in statics:
		mi.material_override = material
		mi.layers = 1 << (LAYER_BAKED - 1)
	if direct_tex.size() == 2 and albedo != null:
		material.set_shader_parameter("direct_r", direct_tex[0])
		material.set_shader_parameter("direct_g", direct_tex[1])
		_build_shadow_mask(statics, direct.keys())
		material.set_shader_parameter("shadow_mask", _mask_viewport.get_texture())
		_set_atlas(is_visible_in_tree())


## The shadow mask: the same view, the static station alone in white, lit by copies of the two key
## suns in pure red and green with their shadows on. Each pixel says how much of each sun gets
## through the moving parts (their shadow-only copies ride with them); the station's material adds
## that much of each sun's baked direct light. A light that casts shadows can't do this itself in
## Compatibility (its pass is blended in sRGB space and can't take light away; measured 2026-11-30).
## Only this camera sees LAYER_MASK, so the copies light nothing else, and the static copies cast
## no shadows (their own shadows are in the bake).
var _mask_viewport: SubViewport


func _build_shadow_mask(statics: Array[MeshInstance3D], light_names: Array) -> void:
	var bit := 1 << (LAYER_MASK - 1)
	camera.cull_mask &= ~bit
	_mask_viewport = SubViewport.new()
	_mask_viewport.world_3d = viewport.find_world_3d()
	_mask_viewport.size = viewport.size
	_mask_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.add_child(_mask_viewport)
	var cam := Camera3D.new()
	cam.projection = camera.projection
	cam.keep_aspect = camera.keep_aspect
	cam.near = camera.near
	cam.far = camera.far
	cam.size = camera.size
	cam.frustum_offset = camera.frustum_offset
	cam.transform = camera.transform
	cam.cull_mask = bit
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(1, 1, 0) # off the station: both suns through (antialiased edges)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.BLACK
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	cam.environment = env
	_mask_viewport.add_child(cam)
	cam.current = true
	var white := ShaderMaterial.new()
	white.shader = Shader.new()
	white.shader.code = """shader_type spatial;
render_mode ambient_light_disabled;
void fragment() { ALBEDO = vec3(1.0); }
void light() { DIFFUSE_LIGHT += ATTENUATION * LIGHT_COLOR / PI; }
"""
	for mi in statics:
		var copy := MeshInstance3D.new()
		copy.mesh = mi.mesh
		copy.layers = bit
		copy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		copy.material_override = white
		mi.add_child(copy)
	# Casters must be seen by the mask's camera: shadow-only copies of the moving parts.
	var movers: Array = turning.find_children("*", "MeshInstance3D", true, false) if turning != null else []
	for f in _flights:
		movers.append_array((f.node as Node).find_children("*", "MeshInstance3D", true, false))
	var two_sided := StandardMaterial3D.new()
	two_sided.cull_mode = BaseMaterial3D.CULL_DISABLED # thin blades seen edge-on to the sun
	for mi: MeshInstance3D in movers:
		if not mi.visible or (mi.material_override is ShaderMaterial and _jets.has(mi.material_override)):
			continue
		var caster := MeshInstance3D.new()
		caster.mesh = mi.mesh
		caster.layers = bit
		caster.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		caster.material_override = two_sided
		mi.add_child(caster)
	var colors := [Color(1, 0, 0), Color(0, 1, 0)]
	for i in light_names.size():
		var sun := viewport.find_child(str(light_names[i]), true, false) as DirectionalLight3D
		if sun == null:
			continue
		var copy := sun.duplicate() as DirectionalLight3D
		copy.name = sun.name + "Mask"
		copy.light_color = colors[i]
		copy.light_energy = 1.0
		copy.layers = bit # a camera draws only the lights on its cull mask's layers
		copy.light_cull_mask = 0xFFFFF # and a light's shadow casters must be in its cull mask
		copy.shadow_enabled = true
		# One cascade over the station only (the camera is about 5 away): the thin blades need
		# the texels (measured 2026-11-30: PSSM over 30 units left them a blur).
		copy.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
		copy.directional_shadow_max_distance = 8.0
		viewport.add_child(copy)
		copy.global_transform = sun.global_transform


## The turning group and the fighters: Godot's own lights on their baked material maps
## (bake_pbr.py: base colour, ORM, normal, emission in one atlas).
func _build_pbr(dir: String, model: Node) -> void:
	var info: Variant = _info.get("pbr")
	if not info is Dictionary:
		return
	var material := ORMMaterial3D.new()
	material.albedo_texture = _load_texture(dir + "/" + str(info.albedo), true)
	material.orm_texture = _load_texture(dir + "/" + str(info.orm), true)
	material.normal_enabled = true
	material.normal_texture = _load_texture(dir + "/" + str(info.normal), true)
	material.emission_enabled = true
	material.emission_texture = _load_texture(dir + "/" + str(info.emission), true)
	material.emission_energy_multiplier = float(info.emission_scale)
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	material.cull_mode = BaseMaterial3D.CULL_DISABLED # some parts' normals point inward (Cycles didn't mind)
	var prefix := str(info.prefix)
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		for i in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(i)
			if m != null and m.resource_name.begins_with(prefix):
				mi.set_surface_override_material(i, material)


## The two fighters make two passes a loop (PASS seconds each): in from behind the camera, past
## their poses in the still, a wide arc round the head's left side and behind it, then a smooth
## run off the right of the screen, speeding up. Two roughly parallel lanes: the leader (Fighter2,
## lower and ahead in the still) on the inner lane meets each turn first. They bank into turns
## (smoothed, at most MAX_BANK, never a roll) and shrink to FAR_SCALE as they fly away, which
## sells the station's size; off screen at each pass's seam. A blue light at each fighter's engines
## lights the hull it passes (the baked station too, see _build_baked).
const PASS := 30.0             # seconds a pass; two a loop
const STILL_TIME := 6.0        # seconds into a pass when the fighters are where the still has them
const FLIGHT_SPEED := 0.9      # station units a second (the head is 1.44 in radius)
const EXIT_BOOST := 1.0        # extra speed, eased in after the turn behind the station
const MAX_BANK := deg_to_rad(30.0)
const BANK_GAIN := 1.2         # bank = atan(gain x curvature), capped
const FAR_SCALE := 0.75
const STEP := 1.0 / 120.0      # the flight is tabulated at this time step
const LANES := {"Fighter2": {"scale": 0.85, "height": -0.05}, "Fighter1": {"scale": 1.0, "height": 0.2}}
# Control points of a cubic B-spline (x, z; the station's axis is the origin): the curve stays
# near them without passing through, and its curvature changes continuously, so there is no
# straight run anywhere. In from behind the camera past the still poses, round the head's left
# side and behind it, then out to the right drifting a little towards the camera.
const CONTROLS: Array[Vector2] = [Vector2(-6.6, 7.8), Vector2(-4.6, 5.4), Vector2(-3.0, 2.9),
		Vector2(-2.6, 0.4), Vector2(-2.2, -2.0), Vector2(0.2, -3.0), Vector2(3.0, -2.0),
		Vector2(5.0, 0.4), Vector2(7.0, 2.8), Vector2(8.5, 5.0), Vector2(9.5, 7.0)]
const APPROACH := 3        # the first CONTROLS that move with each fighter's still pose
const TURN := [3, 6]       # the CONTROLS round the station (the inner lane is drawn in)
const BEHIND := 5          # the CONTROLS behind the station: fully shrunk there
const OUT := 7             # back to full size by here (on screen still at 32:9, near the edge at 16:9)
const ENGINE_LIGHT := Color(0.45, 0.65, 1.0)
var _flights: Array[Dictionary] = []


func _lane_point(i: int, p0: Vector3, lane: Dictionary) -> Vector3:
	var c: Vector2 = CONTROLS[i]
	if i < APPROACH: # keep the formation of the still: offset by this fighter's pose from the trailer's
		var off := p0 - Vector3(-2.804, -0.36, 3.044)
		return Vector3(c.x, p0.y, c.y) + Vector3(off.x, 0.0, off.z)
	var k: float = lane.scale if i >= TURN[0] and i <= TURN[1] else lerpf(float(lane.scale), 1.0, 0.5)
	var y: float = lane.height + 0.3 * clampf((i - 6) / 3.0, 0.0, 1.0)
	return Vector3(c.x * k, y, c.y * k)


func _flight_curve(p0: Vector3, lane: Dictionary) -> Curve3D:
	var ctrl: Array[Vector3] = []
	for i in CONTROLS.size():
		ctrl.append(_lane_point(i, p0, lane))
	var curve := Curve3D.new()
	curve.bake_interval = 0.02
	for i in ctrl.size() - 3: # uniform cubic B-spline, densely sampled
		for j in 32:
			var u := j / 32.0
			var b0 := (1.0 - u) ** 3 / 6.0
			var b1 := (3.0 * u ** 3 - 6.0 * u ** 2 + 4.0) / 6.0
			var b2 := (-3.0 * u ** 3 + 3.0 * u ** 2 + 3.0 * u + 1.0) / 6.0
			var b3 := u ** 3 / 6.0
			curve.add_point(ctrl[i] * b0 + ctrl[i + 1] * b1 + ctrl[i + 2] * b2 + ctrl[i + 3] * b3)
	return curve


## The pass tabulated in time: position, heading, bank and scale every STEP seconds.
func _flight_table(curve: Curve3D, s_still: float, s_far: float, s_out: float) -> Dictionary:
	var length := curve.get_baked_length()
	# bank along the path, from the signed curvature, smoothed over about a unit either side
	const DS := 0.05
	var n := int(length / DS) + 1
	var raw := PackedFloat32Array()
	raw.resize(n)
	for i in n:
		var s := i * DS
		var a := curve.sample_baked(maxf(s - 0.3, 0.0), true)
		var p := curve.sample_baked(s, true)
		var b := curve.sample_baked(minf(s + 0.3, length), true)
		var fwd := (b - a).normalized()
		var right := fwd.cross(Vector3.UP).normalized()
		var bend := (a + b - 2.0 * p) / (0.3 * 0.3)
		raw[i] = clampf(atan(BANK_GAIN * bend.dot(right)), -MAX_BANK, MAX_BANK)
	var bank := PackedFloat32Array()
	bank.resize(n)
	const W := 20 # +-1 unit
	for i in n:
		var sum := 0.0
		var cnt := 0
		for j in range(maxi(i - W, 0), mini(i + W + 1, n)):
			sum += raw[j]
			cnt += 1
		bank[i] = sum / cnt
	var s_turn := s_far + 2.0
	var xs: Array[Transform3D] = []
	var s := 0.0
	var t_still := 0.0
	while s < length:
		if s <= s_still:
			t_still = xs.size() * STEP
		var boost := 1.0 + EXIT_BOOST * smoothstep(s_turn, s_turn + 4.0, s)
		var p := curve.sample_baked(s, true)
		var fwd := (curve.sample_baked(minf(s + 0.1, length), true) - curve.sample_baked(maxf(s - 0.1, 0.0), true)).normalized()
		var roll: float = bank[mini(int(s / DS), n - 1)]
		var size := lerpf(1.0, FAR_SCALE, smoothstep(s_still, s_far, s))
		size = lerpf(size, 1.0, smoothstep(s_far + 1.5, s_out, s)) # growing again on the way out
		var basis := Basis(fwd, roll) * Basis.looking_at(fwd, Vector3.UP)
		xs.append(Transform3D(basis.scaled_local(Vector3.ONE * size), p))
		s += FLIGHT_SPEED * boost * STEP
	return {"frames": xs, "t_still": t_still}


func _build_flights(model: Node) -> void:
	var info: Variant = _info.get("fighters")
	if not info is Dictionary:
		return
	for fighter_name: String in LANES:
		var node := model.find_child(fighter_name, true, false) as Node3D
		if node == null or not info.has(fighter_name):
			continue
		var pose: Dictionary = info[fighter_name]
		var p0 := _vec(pose.position)
		var lane: Dictionary = LANES[fighter_name]
		var curve := _flight_curve(p0, lane)
		var s_still := curve.get_closest_offset(p0)
		var s_far := curve.get_closest_offset(_lane_point(BEHIND, p0, lane))
		var s_out := curve.get_closest_offset(_lane_point(OUT, p0, lane))
		var table := _flight_table(curve, s_still, s_far, s_out)
		var jets := Vector3.ZERO
		var n := 0
		for mi in _materials_named(node, "EngineJet"):
			jets += mi.global_position
			n += 1
		var light := OmniLight3D.new()
		light.light_color = ENGINE_LIGHT
		light.light_energy = 3.0
		light.omni_range = 2.0
		light.omni_attenuation = 1.6
		# the hull and the ring only: at its own tail the light blows the fighter out
		light.light_cull_mask = (1 << (LAYER_STATION - 1)) | (1 << (LAYER_BAKED - 1))
		viewport.add_child(light)
		_flights.append({"node": node, "frames": table.frames, "t_still": table.t_still,
			"scale": node.global_basis.get_scale().x,
			"jets": node.global_transform.affine_inverse() * (jets / maxi(n, 1)), "light": light})


func _fly() -> void:
	for f in _flights:
		var frames: Array[Transform3D] = f.frames
		var u := fposmod(loop_time - STILL_TIME + float(f.t_still), PASS)
		var i := int(u / STEP)
		var shown := i + 1 < frames.size()
		var node: Node3D = f.node
		node.visible = shown
		(f.light as Light3D).visible = shown
		if not shown:
			continue
		var x := frames[i].interpolate_with(frames[i + 1], u / STEP - i)
		node.global_transform = Transform3D(x.basis.scaled(Vector3.ONE * float(f.scale)), x.origin)
		(f.light as Light3D).global_position = node.global_transform * (f.jets as Vector3)


## The engine plumes (compose.py jet_material): blue emission over transparency, densest at the
## nozzle and fading to the tip, broken into wisps by noise squeezed across the jet and stretched
## along it (added to what is behind); the wisps stream backwards. The cones run along their mesh's local Y, nozzle at the
## bottom. They only show while the fighters are on screen, so their time needn't loop.
const JET_SHADER := """
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;
uniform vec3 aabb_pos;
uniform vec3 aabb_size;
uniform vec3 glow;
uniform float time_s = 0.0;
uniform float seed = 0.0;
varying vec3 gen;
float hash(vec3 p) {
	p = fract(p * 0.3183099 + 0.1);
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}
float vnoise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash(i), hash(i + vec3(1, 0, 0)), f.x), mix(hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), f.x), mix(hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}
float fbm(vec3 p) {
	float sum = 0.0, amp = 0.5, norm = 0.0;
	for (int o = 0; o < 5; o++) {
		sum += amp * vnoise(p);
		norm += amp;
		amp *= 0.65;
		p *= 2.0;
	}
	return sum / norm;
}
void vertex() {
	vec3 g = (VERTEX - aabb_pos) / aabb_size;
	gen = vec3(g.x, g.z, g.y); // Blender's generated coordinates: z from the nozzle (0) to the tip (1)
}
void fragment() {
	float fade = pow(clamp(1.0 - gen.z, 0.0, 1.0), 1.6);
	vec3 p = vec3(gen.x * 27.0, gen.y * 27.0, (gen.z - time_s * 1.6) * 3.6) + seed;
	p += 0.8 * vec3(vnoise(p * 0.5 + 7.1), vnoise(p * 0.5 + 3.3), 0.0); // Blender's distortion
	float wisp = smoothstep(0.45, 0.70, fbm(p));
	// Cycles adds the emission before its tonemap; Compatibility tonemaps each object, so a
	// see-through blend dims the plume: add it instead (the same over the dark sky)
	ALBEDO = inv3(glow * clamp(fade * wisp * 0.5, 0.0, 1.0));
}
"""
var _jets: Array[ShaderMaterial] = []


func _build_jets(model: Node) -> void:
	var shader := Shader.new()
	shader.code = "shader_type spatial;\n" + INV_DECODE + JET_SHADER
	var i := 0
	for mi in _materials_named(model, "EngineJet"):
		var box := mi.mesh.get_aabb()
		var material := ShaderMaterial.new()
		material.shader = shader
		material.set_shader_parameter("aabb_pos", box.position)
		material.set_shader_parameter("aabb_size", box.size)
		material.set_shader_parameter("glow", Vector3(0.12, 0.35, 1.0) * 4.0)
		material.set_shader_parameter("seed", 13.7 * i)
		mi.material_override = material
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_jets.append(material)
		i += 1


## The fly-by sound (owner, 2026-11-29: the baked pass-by "fits what I'm going for and gets out
## of the way"; a Doppler roar on the engines was tried and dropped). Nox_Sound's jet pass-by
## (CC0, see title/scene/SOUNDS.md), with its own Doppler and left-to-right pan, once a pass: its
## climax just after the leader enters the frame (at the camera pass it came before they were on
## screen). When that is depends on the window's shape (the camera keeps the height, so a wider
## window sees them sooner), so it is worked out for the current size (_entry_time).
var sound_volume := 1.0 # 0..1, the game's sound volume (the lobby sets it)
const FLYBY_AFTER_ENTRY := 0.5
const FLYBY_FILE_PEAK := 3.385 # the loudest moment of flyby_jet.ogg
var _entry_size := Vector2i.ZERO
var _entry_loop_time := 5.0
var _flyby: AudioStreamPlayer
var _last_time := 0.0


func _build_sound(dir: String) -> void:
	var path := dir + "/flyby_jet.ogg"
	var stream: AudioStream = load(path) if ResourceLoader.exists(path) \
			else AudioStreamOggVorbis.load_from_file(path) if FileAccess.file_exists(path) else null
	if stream == null:
		return
	_flyby = AudioStreamPlayer.new()
	_flyby.stream = stream
	viewport.add_child(_flyby)


## Loop seconds (in the first pass) when the leader first comes into view in this window.
func _entry_time() -> float:
	if _flights.is_empty():
		return _entry_loop_time
	var vs := Vector2i(viewport.size)
	if vs == _entry_size:
		return _entry_loop_time
	_entry_size = vs
	var f: Dictionary = _flights[0] # the leader
	var frames: Array[Transform3D] = f.frames
	for i in range(0, frames.size(), 3):
		var p := frames[i].origin
		if camera.is_position_in_frustum(p):
			_entry_loop_time = i * STEP + STILL_TIME - float(f.t_still)
			break
	return _entry_loop_time


func _baked_flyby() -> void:
	if _flyby == null or frozen:
		return
	var start := _entry_time() + FLYBY_AFTER_ENTRY - FLYBY_FILE_PEAK
	if fposmod(loop_time - start, PASS) < fposmod(_last_time - start, PASS): # crossed the start
		_flyby.volume_db = linear_to_db(maxf(sound_volume, 1e-4))
		_flyby.play()


## The red beacons (masts and cage): each blinks with its own period (a divisor of the loop) and
## phase, like the lights on a radio mast.
const BEACON_PERIODS := [3.0, 4.0, 5.0, 6.0]
var _beacons: Array[ShaderMaterial] = []


func _build_beacons(model: Node) -> void:
	var info: Variant = _info.get("beacons")
	if not info is Dictionary:
		return
	var e: Array = info.emission_linear
	var shader := Shader.new()
	shader.code = "shader_type spatial;\nrender_mode unshaded;\n" + INV_DECODE + """
uniform vec3 glow;
uniform float period = 4.0;
uniform float phase = 0.0;
uniform float loop_time = 0.0;
void fragment() {
	float t = fract(loop_time / period + phase);
	float on = smoothstep(0.0, 0.04, t) * (1.0 - smoothstep(0.22, 0.32, t)); // a short flash, soft ends
	ALBEDO = inv3(glow * mix(0.04, 1.0, on));
}
"""
	for mi in _materials_named(model, str(info.material)):
		var material := ShaderMaterial.new()
		material.shader = shader
		material.set_shader_parameter("glow", Vector3(e[0], e[1], e[2]) * float(info.strength))
		var h := absi(String(mi.name).hash())
		material.set_shader_parameter("period", BEACON_PERIODS[h % BEACON_PERIODS.size()])
		material.set_shader_parameter("phase", float((h >> 8) % 1000) / 1000.0)
		mi.material_override = material
		_beacons.append(material)


func _build_lights() -> void:
	for item: Dictionary in _info.get("lights", []):
		var mask := 0
		for group: String in item.get("lights", []):
			mask |= 1 << ((LAYER_STATION if group == "station" else LAYER_FIGHTERS) - 1)
		var c: Array = item.color
		var light: Light3D
		if item.type == "SUN":
			var sun := DirectionalLight3D.new()
			var d := _vec(item.direction).normalized()
			var up := Vector3.UP if absf(d.dot(Vector3.UP)) < 0.99 else Vector3.RIGHT
			sun.basis = Basis.looking_at(d, up)
			sun.light_angular_distance = float(item.get("angle_deg", 0.0))
			# Shadows from the lights that model the station (its own key and side light).
			sun.shadow_enabled = mask & (1 << (LAYER_STATION - 1)) != 0 and float(item.energy) > 0.4
			sun.directional_shadow_max_distance = 30.0
			light = sun
			viewport.add_child(light)
		elif item.type == "POINT":
			var omni := OmniLight3D.new()
			# Blender links these to the neck and buttresses only; a short range keeps them off
			# the platforms below (Godot can't link a light to part of the joined turning mesh)
			omni.omni_range = 0.6
			omni.omni_attenuation = 2.0
			mask |= 1 << (LAYER_BAKED - 1) # left out of the bake: they turn, so their spill does
			light = omni
			if turning != null:
				turning.add_child(omni)
				omni.global_position = _vec(item.position)
			else:
				viewport.add_child(omni)
				omni.position = _vec(item.position)
		else:
			continue
		light.name = str(item.name)
		light.light_color = Color(c[0], c[1], c[2])
		light.light_energy = float(item.energy)
		light.light_cull_mask = mask
		light.light_specular = 1.0


## The shadow mask's four shadowed suns share Godot's one directional shadow atlas: at the
## project's 4096 the blades' shadows were a blur, so the title raises it to 8192 (16-bit depth,
## 128 MB) while it shows, and gives the project's size back when hidden or gone.
const MASK_ATLAS := 8192
var _atlas_raised := false


func _set_atlas(raise: bool) -> void:
	if raise == _atlas_raised or _mask_viewport == null:
		return
	_atlas_raised = raise
	var size: int = MASK_ATLAS if raise else int(ProjectSettings.get_setting("rendering/lights_and_shadows/directional_shadow/size", 4096))
	RenderingServer.directional_shadow_atlas_set_size(size, bool(ProjectSettings.get_setting("rendering/lights_and_shadows/directional_shadow/16_bits", true)) or raise)


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED:
		_set_atlas(is_visible_in_tree())
		if not is_visible_in_tree() and _flyby != null:
			_flyby.stop() # off the title (a game started): no fly-by over it
	elif what == NOTIFICATION_EXIT_TREE:
		_set_atlas(false)


func _process(delta: float) -> void:
	if _mask_viewport != null:
		_mask_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if is_visible_in_tree() else SubViewport.UPDATE_DISABLED
		if _mask_viewport.size != viewport.size:
			_mask_viewport.size = viewport.size
	if not is_visible_in_tree():
		return
	if not frozen:
		loop_time = fmod(loop_time + delta, TURN_PERIOD)
	if turning != null:
		# Negative angle: clockwise seen from above (the station's head end), the owner's choice.
		turning.basis = _turn_base * Basis(Vector3.UP, -TAU * loop_time / TURN_PERIOD)
	for material in _beacons:
		material.set_shader_parameter("loop_time", loop_time)
	_fly()
	_baked_flyby()
	_last_time = loop_time
	for material in _jets:
		material.set_shader_parameter("time_s", loop_time)
