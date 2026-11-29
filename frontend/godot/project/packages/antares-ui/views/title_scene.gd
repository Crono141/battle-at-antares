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
	_build_baked(dir, model)
	_build_pbr(dir, model)
	_build_beacons(model)
	_build_flights(model)
	for mi in _materials_named(model, "EngineJet"): # the jets get their own shader (WP3.13f, to do)
		mi.visible = false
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
		return load(path) as Texture2D
	if not FileAccess.file_exists(path):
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
	var shader := Shader.new()
	if albedo == null:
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
	for mi in _materials_named(model, str(info.material)):
		mi.material_override = material
		mi.layers = 1 << (LAYER_BAKED - 1)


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


## The two fighters fly in from behind the camera, pass their poses in the still at STILL_TIME,
## arc round behind the head close to the hull and leave on the right; off screen at the loop's
## seam. Two roughly parallel paths: the leader (Fighter2, lower, ahead in the still) on the
## inner lane meets each turn first; each banks with its own path's curvature. A blue light at
## each fighter's engines lights the hull it passes (the baked station too, see _build_baked).
const STILL_TIME := 8.0      # seconds into the loop when the fighters are where the still has them
const FLIGHT_SPEED := 0.45   # station units a second (the head is 1.44 in radius)
const BANK := 1.8            # lean into a turn: up tilts by atan(BANK * curvature)
const LANES := {"Fighter2": {"radius": 1.95, "height": -0.1}, "Fighter1": {"radius": 2.35, "height": 0.25}}
const ENGINE_LIGHT := Color(0.45, 0.65, 1.0)
var _flights: Array[Dictionary] = []


func _flight_curve(p0: Vector3, fwd: Vector3, lane: Dictionary) -> Curve3D:
	var r: float = lane.radius
	var y: float = lane.height
	var pts: Array[Vector3] = [p0 - fwd * 4.5, p0, p0 + fwd * 1.1]
	for deg in [155.0, 190.0, 225.0, 260.0, 295.0, 330.0, 365.0, 395.0]:
		var a := deg_to_rad(deg)
		pts.append(Vector3(r * cos(a), y + 0.1 * sin(a * 2.0), r * sin(a)))
	pts.append(Vector3(3.4, y + 0.3, 2.9))
	pts.append(Vector3(7.5, y + 0.6, 6.0))
	var curve := Curve3D.new()
	curve.bake_interval = 0.02
	for i in pts.size():
		var prev := pts[maxi(i - 1, 0)]
		var next := pts[mini(i + 1, pts.size() - 1)]
		var h := (next - prev) / 6.0 # Catmull-Rom
		if i == 1: # through the still's pose along the still's heading
			h = fwd * (next - prev).length() / 6.0
		curve.add_point(pts[i], -h, h)
	return curve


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
		var curve := _flight_curve(p0, _vec(pose.forward).normalized(), LANES[fighter_name])
		var jets := Vector3.ZERO
		var n := 0
		for mi in _materials_named(node, "EngineJet"):
			jets += mi.global_position
			n += 1
		var light := OmniLight3D.new()
		light.light_color = ENGINE_LIGHT
		light.light_energy = 5.0
		light.omni_range = 1.4
		light.omni_attenuation = 1.6
		# the hull and the ring only: at its own tail the light blows the fighter out
		light.light_cull_mask = (1 << (LAYER_STATION - 1)) | (1 << (LAYER_BAKED - 1))
		viewport.add_child(light)
		_flights.append({"node": node, "curve": curve, "s0": curve.get_closest_offset(p0),
			"scale": node.global_basis.get_scale().x,
			"jets": node.global_transform.affine_inverse() * (jets / maxi(n, 1)), "light": light})


func _fly() -> void:
	for f in _flights:
		var curve: Curve3D = f.curve
		var node: Node3D = f.node
		var s: float = f.s0 + FLIGHT_SPEED * (loop_time - STILL_TIME)
		var shown := s > 0.0 and s < curve.get_baked_length()
		node.visible = shown
		(f.light as Light3D).visible = shown
		if not shown:
			continue
		const D := 0.15
		var p := curve.sample_baked(s, true)
		var a := curve.sample_baked(s - D, true)
		var b := curve.sample_baked(s + D, true)
		var bend := (a + b - 2.0 * p) / (D * D) # towards the turn's centre, length = curvature
		var up := (Vector3.UP + bend * BANK).normalized()
		var basis := Basis.looking_at((b - a).normalized(), up).scaled_local(Vector3.ONE * float(f.scale))
		node.global_transform = Transform3D(basis, p)
		(f.light as Light3D).global_position = node.global_transform * (f.jets as Vector3)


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


func _process(delta: float) -> void:
	if not frozen:
		loop_time = fmod(loop_time + delta, TURN_PERIOD)
	if turning != null:
		# Negative angle: clockwise seen from above (the station's head end), the owner's choice.
		turning.basis = _turn_base * Basis(Vector3.UP, -TAU * loop_time / TURN_PERIOD)
	for material in _beacons:
		material.set_shader_parameter("loop_time", loop_time)
	_fly()
