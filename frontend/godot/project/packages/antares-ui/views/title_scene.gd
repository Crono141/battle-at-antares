extends SubViewportContainer
## The animated title (WP3.13f): the station and fighters in 3D behind the title's frame, from
## title/scene/ (Moo2Mods work/title-art/station/godot_export.py):
##   station.glb  nodes "Turning" (ring, arms, platforms, buttresses: turns about its local Y),
##                "Static" (the rest of the station), "Fighter1", "Fighter2"
##   scene.json   the title camera, the lights (Blender's, with their light linking as groups), the
##                ambient, the sky image's projection
##   sky.exr      the sky (stars and nebula) through the title camera with a margin, scene-linear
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

var viewport: SubViewport
var camera: Camera3D
var turning: Node3D
var frozen := false # true: time stays at `loop_time` (checks against the still)
var loop_time := 0.0
var _info := {}
var _turn_base := Basis()


static func dir_of() -> String:
	return (load("res://packages/antares-ui/views/title_scene.gd") as Script).resource_path.get_base_dir().get_base_dir() + "/title/scene"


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
		COLOR = (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) ? vec3(0.0) : inv3(texture(sky_tex, uv).rgb);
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


func _load_texture(path: String) -> Texture2D:
	if ResourceLoader.exists(path):
		return load(path) as Texture2D
	if not FileAccess.file_exists(path):
		return null
	var image := Image.load_from_file(path)
	return ImageTexture.create_from_image(image) if image != null else null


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
			omni.omni_range = 3.0
			omni.omni_attenuation = 2.0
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
		turning.basis = _turn_base * Basis(Vector3.UP, TAU * loop_time / TURN_PERIOD)
