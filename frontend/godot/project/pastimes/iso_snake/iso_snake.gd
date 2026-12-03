extends Control
## Iso Snake, a pastime for the network wait (WP6.10): the owner's HTML5 game (ISOSnake/index.html,
## three.js) ported to Godot. snake_logic.gd holds the rules; this draws them in a 3D world of its
## own (a SubViewport) with the menus and HUD over it, plays the baked sounds
## (tools/bake_iso_snake_audio.py) and takes the keys while it has focus.
##
## The host (views/net_wait.gd) calls pastime_pause() when the pointer leaves the game's area or the
## window, and pastime_active(false) when the wait ends (sound off, nothing runs); a click on the
## area gives it the keys back. Controls as the original: arrows / WASD steer, Shift sprints, Space
## or P pauses, R restarts; a gamepad's d-pad and A / B work too.

const Logic := preload("res://pastimes/iso_snake/snake_logic.gd")
const GRID := Logic.GRID
const MUSIC_LOOP_S := 15.272727 # bar 7 (bake_iso_snake_audio.py)
const CAM_FOLLOW := 2.03 # per second: the original's 8/240 per frame at 60 frames a second
const Scores := preload("res://pastimes/scores.gd")
var _scores_path := Scores.path("iso_snake") # user://pastimes/iso_snake_scores.json, as before
## A score was saved or the list cleared (the title's Pastimes room refreshes its table).
signal scores_changed
const AZIM := deg_to_rad(22.5)
const ELEV := deg_to_rad(35.0)
const VIOLET := Color("7d5cff")
## three.js r160 (the original's) lights physically: diffuse is albedo / PI times the light, where
## Godot's is albedo times the light, so the original's intensities came out about 3x too bright
## here ("a little bright and washed out", owner, 2026-11-30). Emission is the same in both.
const LIGHT_SCALE := 1.0 / PI

var logic := Logic.new()
var state := "menu" # menu, difficulty, playing, paused, dying, highscores, nameentry
var _active := true
var _sprint := false
var _tick_acc := 0.0
var _focus := 0 # the keyboard's place in the open menu
var _pending_score := {}

var _container: SubViewportContainer
var _viewport: SubViewport
var _world: Node3D
var _camera: Camera3D
var _sun: DirectionalLight3D
var _cam_target := Vector3(Logic.O, 0, Logic.O)
var _rooms := {} # room id -> {node, mats, fence, walls, orbs: {cell: {node, light, phase}}}
var _corridor_node: Node3D
var _corridor_mats: Array = []
var _corridor_fade_in := -1.0
var _fading: Array = [] # [{nodes, mats, t}]
var _snake_nodes: Array = []
var _arrow: MeshInstance3D
var _time := 0.0

var _hud_score: Label
var _hud_level: Label
var _hud_hint: Label
var _overlay: ColorRect
var _panel: VBoxContainer
var _items: Array = [] # the open menu's buttons, in keyboard order
var _banner: Label
var _banner_t := -1.0
var _name_edit: LineEdit
var _sfx_slider: HSlider
var _music_slider: HSlider

var _music: AudioStreamPlayer
var _sfx := {} # name -> AudioStreamPlayer
var _sfx_volume := 1.0
var _music_volume := 1.0 # 1.0 is the original's level (its slider's 40)

var _mats := {}
var _floor_tex: ImageTexture


func _ready() -> void:
	focus_mode = Control.FOCUS_ALL
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build_stage()
	_build_hud()
	_build_audio()
	resized.connect(_on_resized)
	_on_resized()
	# It runs while it has the keys (owner, 2026-11-30): a click on the chat line, say, pauses it.
	focus_exited.connect(pastime_pause)
	logic.set_difficulty("easy")
	_new_world()
	_show_menu()


# ------------------------------------------------------------------ host API

## The pointer left the game or the window, or the wait is over: a running game pauses.
func pastime_pause() -> void:
	if state == "playing":
		_pause_game()


## Off: nothing runs and the sound stops (the wait screen closed). On: as it was, paused.
func pastime_active(on: bool) -> void:
	_active = on
	_sprint = false
	if not on:
		pastime_pause()
		_music.stream_paused = true # back on when the player resumes (_resume), not by itself
	for p: AudioStreamPlayer in _sfx.values():
		if not on:
			p.stop()


# ------------------------------------------------------------------ the stage

func _build_stage() -> void:
	_container = SubViewportContainer.new()
	_container.stretch = true
	_container.set_anchors_preset(Control.PRESET_FULL_RECT)
	_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_container)
	_viewport = SubViewport.new()
	_viewport.own_world_3d = true
	_viewport.msaa_3d = Viewport.MSAA_4X
	_viewport.handle_input_locally = false
	_container.add_child(_viewport)
	_world = Node3D.new()
	_viewport.add_child(_world)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("0d0b1e")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("bfd0ff")
	env.ambient_light_energy = 0.55 * LIGHT_SCALE
	var we := WorldEnvironment.new()
	we.environment = env
	_world.add_child(we)
	_camera = Camera3D.new()
	_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_camera.keep_aspect = Camera3D.KEEP_HEIGHT
	_camera.size = GRID * 0.72 * 2.0
	_camera.near = 1.0
	_camera.far = 200.0
	_world.add_child(_camera)
	_sun = DirectionalLight3D.new()
	_sun.light_energy = 1.4 * LIGHT_SCALE
	_sun.shadow_enabled = true
	_sun.shadow_bias = 0.03
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	_sun.directional_shadow_max_distance = 140.0
	_world.add_child(_sun)
	# From (70, 60, 15) towards the target, as the original's sun.
	_sun.basis = Basis.looking_at(-Vector3(70, 60, 15).normalized(), Vector3.UP)
	_build_materials()


func _build_materials() -> void:
	_mats.fence = _mat(Color("2a2438"), 0.8)
	_mats.wall = _mat(Color("ff4d6d"), 0.45, 0.1)
	_mats.head = _mat(Color("b6ff3c"), 0.35)
	_mats.head.emission_enabled = true
	_mats.head.emission = Color("2d4d00")
	_mats.head.emission_energy_multiplier = 0.6
	_mats.body = [Color("7dff4d"), Color("4dff9e"), Color("2ee6ff")].map(func(c: Color) -> StandardMaterial3D: return _mat(c, 0.45, 0.15))
	_floor_tex = ImageTexture.create_from_image(_checker_image())
	_mats.floor = _mat(Color.WHITE, 0.9)
	_mats.floor.albedo_texture = _floor_tex
	_mats.tile_a = _mat(Color.WHITE, 0.9)
	_mats.tile_a.albedo_texture = ImageTexture.create_from_image(_tile_image(Color("1b2a52")))
	_mats.tile_b = _mat(Color.WHITE, 0.9)
	_mats.tile_b.albedo_texture = ImageTexture.create_from_image(_tile_image(Color("16213e")))
	_mats.meshes = {
		"fence": _box(Vector3(1, 0.35, 1)), "wall": _box(Vector3(1, 0.85, 1)),
		"body": _box(Vector3(0.82, 0.5, 0.82)), "head": _box(Vector3(0.92, 0.66, 0.92)),
	}
	var tile := PlaneMesh.new()
	tile.size = Vector2(1, 1)
	_mats.meshes.tile = tile
	var orb := SphereMesh.new()
	orb.radius = 0.34
	orb.height = 0.68
	_mats.meshes.orb = orb


static func _mat(c: Color, rough: float, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m


static func _box(s: Vector3) -> BoxMesh:
	var b := BoxMesh.new()
	b.size = s
	return b


func _checker_image() -> Image:
	var img := Image.create(GRID * 32, GRID * 32, false, Image.FORMAT_RGBA8)
	var line := Color(0.49, 1.0, 0.7, 0.10)
	for y in GRID:
		for x in GRID:
			img.fill_rect(Rect2i(x * 32, y * 32, 32, 32), Color("16213e") if (x + y) % 2 else Color("1b2a52"))
	for i in GRID + 1:
		for k in GRID * 32:
			for t in 2:
				var a := clampi(i * 32 - 1 + t, 0, GRID * 32 - 1)
				img.set_pixel(a, k, img.get_pixel(a, k).blend(line))
				img.set_pixel(k, a, img.get_pixel(k, a).blend(line))
	img.generate_mipmaps()
	return img


static func _tile_image(c: Color) -> Image:
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(c)
	var line := Color(0.49, 1.0, 0.7, 0.10)
	for k in 64:
		for t in [0, 1, 62, 63]:
			img.set_pixel(k, t, img.get_pixel(k, t).blend(line))
			img.set_pixel(t, k, img.get_pixel(t, k).blend(line))
	img.generate_mipmaps()
	return img


## A fresh world for a new run: the old rooms, corridor and snake go.
func _new_world() -> void:
	for r: Dictionary in _rooms.values():
		r.node.queue_free()
	_rooms.clear()
	if _corridor_node:
		_corridor_node.queue_free()
		_corridor_node = null
	for f: Dictionary in _fading:
		for n: Node in f.nodes:
			n.queue_free()
	_fading.clear()
	_clear_arrow()
	logic.reset()
	_mats.head.emission = Color("2d4d00")
	_mats.head.emission_energy_multiplier = 0.6
	_handle_events()
	_cam_target = Vector3(logic.room.center.x, 0, logic.room.center.y)
	_sync_snake(1.0)
	_update_hud()


func _room_view(room: Logic.Room) -> Dictionary:
	if _rooms.has(room.id):
		return _rooms[room.id]
	var node := Node3D.new()
	_world.add_child(node)
	var mats := {"floor": _mats.floor.duplicate(), "fence": _mats.fence.duplicate(), "wall": _mats.wall.duplicate()}
	var floor_mesh := PlaneMesh.new()
	floor_mesh.size = Vector2(GRID, GRID)
	var fl := MeshInstance3D.new()
	fl.mesh = floor_mesh
	fl.material_override = mats.floor
	fl.position = Vector3(room.center.x, 0, room.center.y)
	node.add_child(fl)
	var v := {"node": node, "mats": mats, "orbs": {}, "fence": null, "walls": null}
	_rooms[room.id] = v
	_refresh_room(room)
	return v


## The room's fence (doors open or shut) and walls, as multimeshes.
func _refresh_room(room: Logic.Room) -> void:
	var v: Dictionary = _rooms[room.id]
	for key: String in ["fence", "walls"]:
		if v[key] != null:
			(v[key] as Node).queue_free()
	v.fence = _cells_multimesh(room.fence.keys(), _mats.meshes.fence, 0.175, v.mats.fence)
	v.walls = _cells_multimesh(room.walls.keys(), _mats.meshes.wall, 0.425, v.mats.wall)
	v.node.add_child(v.fence)
	v.node.add_child(v.walls)


static func _cells_multimesh(cells: Array, mesh: Mesh, y: float, mat: Material) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = cells.size()
	for i in cells.size():
		var c: Vector2i = cells[i]
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, Vector3(c.x, y, c.y)))
	var inst := MultiMeshInstance3D.new()
	inst.multimesh = mm
	inst.material_override = mat
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	return inst


func _build_corridor(c: Dictionary) -> void:
	_corridor_node = Node3D.new()
	_world.add_child(_corridor_node)
	var a: Array = []
	var b: Array = []
	for cell: Vector2i in c.floor:
		(b if posmod(cell.x + cell.y, 2) else a).append(cell)
	_corridor_mats = [_mats.tile_a.duplicate(), _mats.tile_b.duplicate(), _mats.fence.duplicate()]
	_corridor_node.add_child(_cells_multimesh(a, _mats.meshes.tile, 0.03, _corridor_mats[0]))
	_corridor_node.add_child(_cells_multimesh(b, _mats.meshes.tile, 0.03, _corridor_mats[1]))
	_corridor_node.add_child(_cells_multimesh((c.fence as Dictionary).keys(), _mats.meshes.fence, 0.175, _corridor_mats[2]))
	_set_alpha(_corridor_mats, 0.0)
	_corridor_fade_in = 0.0


static func _set_alpha(mats: Array, a: float) -> void:
	for m: StandardMaterial3D in mats:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA if a < 1.0 else BaseMaterial3D.TRANSPARENCY_DISABLED
		m.albedo_color.a = a


func _add_orb(room: Logic.Room, cell: Vector2i, colour: int, phase: float) -> void:
	var v := _room_view(room)
	var c := Color.hex((colour << 8) | 0xff)
	var group := Node3D.new()
	group.position = Vector3(cell.x, 0.55, cell.y)
	var m := _mat(c, 0.2)
	m.emission_enabled = true
	m.emission = c
	m.emission_energy_multiplier = 0.45
	var mesh := MeshInstance3D.new()
	mesh.mesh = _mats.meshes.orb
	mesh.material_override = m
	group.add_child(mesh)
	var light := OmniLight3D.new()
	light.light_color = c
	light.omni_range = 5.0
	light.light_energy = 1.2 * LIGHT_SCALE
	light.position.y = 0.2
	group.add_child(light)
	v.node.add_child(group)
	v.mats[str(cell)] = m
	v.orbs[cell] = {"node": group, "mesh": mesh, "light": light, "phase": phase}


func _remove_orb(room: Logic.Room, cell: Vector2i) -> void:
	var v := _room_view(room)
	if v.orbs.has(cell):
		(v.orbs[cell].node as Node).queue_free()
		v.orbs.erase(cell)
		v.mats.erase(str(cell))


## The arrow in the room, three cells in from the door, pointing out through it.
func _place_arrow(c: Dictionary) -> void:
	_clear_arrow()
	var out: Vector2i = Logic.SIDES[c.side]
	var at: Vector2i = (c.door as Vector2i) - out * 3
	var pts := PackedVector2Array([Vector2(0, 0.75), Vector2(0.525, 0), Vector2(0.225, 0), Vector2(0.225, -0.75),
		Vector2(-0.225, -0.75), Vector2(-0.225, 0), Vector2(-0.525, 0)])
	var tris := Geometry2D.triangulate_polygon(pts)
	var verts := PackedVector3Array()
	for i in tris:
		verts.append(Vector3(pts[i].x, 0, -pts[i].y)) # the tip towards -Z
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(0.49, 1.0, 0.3, 0.6)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.no_depth_test = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.render_priority = 10
	_arrow = MeshInstance3D.new()
	_arrow.mesh = mesh
	_arrow.material_override = m
	_arrow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_arrow.position = Vector3(at.x, 0.05, at.y)
	_arrow.rotation.y = atan2(-float(out.x), -float(out.y))
	_world.add_child(_arrow)


func _clear_arrow() -> void:
	if _arrow:
		_arrow.queue_free()
		_arrow = null


func _sync_snake(frac: float) -> void:
	while _snake_nodes.size() < logic.snake.size():
		var m := MeshInstance3D.new()
		_world.add_child(m)
		_snake_nodes.append(m)
	while _snake_nodes.size() > logic.snake.size():
		(_snake_nodes.pop_back() as Node).queue_free()
	for i in logic.snake.size():
		var m: MeshInstance3D = _snake_nodes[i]
		m.mesh = _mats.meshes.head if i == 0 else _mats.meshes.body
		m.material_override = _mats.head if i == 0 else _mats.body[i % 3]
		var cur: Vector2i = logic.snake[i]
		var prev: Vector2i = logic.prev_snake[i] if i < logic.prev_snake.size() else cur
		var p := Vector2(prev).lerp(Vector2(cur), frac)
		m.position = Vector3(p.x, 0.32, p.y)


# ------------------------------------------------------------------ events

func _handle_events() -> void:
	for e: Dictionary in logic.events:
		match e.type:
			"room":
				_room_view(e.room)
			"orb":
				_add_orb(e.room, e.cell, e.colour, e.phase)
			"orb_eaten":
				_remove_orb(e.room, e.cell)
				if not e.get("silent", false):
					_play("munch")
			"level_complete":
				_show_banner("LEVEL %d COMPLETE" % e.level, "level time %s · total time %s" % [_fmt(e.level_s), _fmt(e.total_s)])
				_mats.head.emission_energy_multiplier = 1.4
				get_tree().create_timer(0.2).timeout.connect(func():
					if state == "playing":
						_mats.head.emission_energy_multiplier = 0.6)
			"corridor":
				_room_view(e.to)
				_refresh_room(e.from)
				_refresh_room(e.to)
				_build_corridor(e.corridor)
				_place_arrow(e.corridor)
				_play("door_open")
			"arrived":
				_clear_arrow()
			"severed":
				_play("door_close")
				_refresh_room(logic.room)
				var old: Dictionary = _rooms.get((e.from as Logic.Room).id, {})
				var fade_nodes: Array = []
				var fade_mats: Array = []
				if not old.is_empty():
					fade_nodes.append(old.node)
					fade_mats.append_array(old.mats.values())
					for o: Dictionary in old.orbs.values():
						(o.light as OmniLight3D).visible = false
					_rooms.erase((e.from as Logic.Room).id)
				if _corridor_node:
					fade_nodes.append(_corridor_node)
					fade_mats.append_array(_corridor_mats)
					_corridor_node = null
					_corridor_fade_in = -1.0
				# The severed body, fading with them (not the cells on the shut door).
				var body := Node3D.new()
				_world.add_child(body)
				for i in (e.body as Array).size():
					var cell: Vector2i = e.body[i]
					if logic.room.fence.has(cell):
						continue
					var m := MeshInstance3D.new()
					m.mesh = _mats.meshes.body
					var mat: StandardMaterial3D = _mats.body[(i + logic.snake.size()) % 3].duplicate()
					m.material_override = mat
					fade_mats.append(mat)
					m.position = Vector3(cell.x, 0.32, cell.y)
					body.add_child(m)
				fade_nodes.append(body)
				_fading.append({"nodes": fade_nodes, "mats": fade_mats, "t": 0.0})
			"death":
				_game_over(e.reason)
	logic.events.clear()


# ------------------------------------------------------------------ the loop

func _process(delta: float) -> void:
	if not _active:
		return
	_time += delta
	var frac := 1.0
	if state == "playing":
		logic.total_s += delta
		var interval := logic.tick_interval / (1.5 if _sprint else 1.0)
		_tick_acc = minf(_tick_acc + delta, interval * 3.0)
		while _tick_acc >= interval and state == "playing":
			_tick_acc -= interval
			logic.tick()
			_handle_events()
			_update_hud()
		frac = clampf(_tick_acc / interval, 0.0, 1.0)
	if state != "dying":
		_sync_snake(frac if state == "playing" else 1.0)
	# The camera: on the head (where it is between ticks) in a corridor, else the room's centre.
	if state != "dying" and state != "highscores" and state != "nameentry":
		var target := Vector3(logic.room.center.x, 0, logic.room.center.y)
		if logic.in_transit and not _snake_nodes.is_empty():
			var head: Vector3 = (_snake_nodes[0] as MeshInstance3D).position
			target = Vector3(head.x, 0, head.z)
		_cam_target = _cam_target.lerp(target, 1.0 - exp(-CAM_FOLLOW * delta))
	var off := Vector3(sin(AZIM) * cos(ELEV), sin(ELEV), cos(AZIM) * cos(ELEV)) * 60.0
	_camera.look_at_from_position(_cam_target + off, _cam_target, Vector3.UP)
	# The orbs bob, turn and pulse; the arrow pulses.
	if logic.room and _rooms.has(logic.room.id):
		for o: Dictionary in (_rooms[logic.room.id].orbs as Dictionary).values():
			(o.mesh as Node3D).rotation.y = _time * 1.5 + o.phase
			(o.node as Node3D).position.y = 0.55 + sin(_time * 2.2 + o.phase) * 0.12
			(o.light as OmniLight3D).light_energy = (1.0 + sin(_time * 3.0 + o.phase) * 0.4) * LIGHT_SCALE
	if _arrow:
		var pulse := 0.5 + 0.5 * sin(_time * 5.0)
		(_arrow.material_override as StandardMaterial3D).albedo_color.a = 0.2 + pulse * 0.6
		_arrow.scale = Vector3.ONE * (0.8 + pulse * 0.4)
	# The corridor fades in (0.8 s); the left-behind rooms, corridor and body fade out (2 s).
	if _corridor_fade_in >= 0.0:
		_corridor_fade_in += delta
		var a := minf(1.0, _corridor_fade_in / 0.8)
		_set_alpha(_corridor_mats, a)
		if a >= 1.0:
			_corridor_fade_in = -1.0
	for f: Dictionary in _fading.duplicate():
		f.t += delta
		var a := maxf(0.0, 1.0 - f.t / 2.0)
		_set_alpha(f.mats, a)
		if a <= 0.0:
			for n: Node in f.nodes:
				n.queue_free()
			_fading.erase(f)
	if _banner_t >= 0.0:
		_banner_t += delta
		_banner.modulate.a = clampf(minf(_banner_t / 0.6, (7.0 - _banner_t) / 1.0), 0.0, 1.0)
		if _banner_t >= 7.0:
			_banner_t = -1.0
			_banner.hide()


# ------------------------------------------------------------------ input

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		grab_focus()
		if event.button_index == MOUSE_BUTTON_LEFT:
			match state:
				"paused":
					_resume()
				"highscores":
					_show_menu()
				"nameentry":
					_pending_score = {}
					_show_menu()
		accept_event()
		return
	var key := event as InputEventKey
	if key and key.keycode == KEY_SHIFT:
		_sprint = key.pressed
		accept_event()
		return
	if key and (key.ctrl_pressed or key.alt_pressed or key.meta_pressed):
		return # the window's own shortcuts (Ctrl+G and so on)
	if not (event.is_pressed() and not event.is_echo()):
		if key:
			accept_event()
		return
	var pad := event as InputEventJoypadButton
	var k := key.keycode if key else KEY_NONE
	var up := k in [KEY_UP, KEY_W] or event.is_action_pressed("ui_up")
	var down := k in [KEY_DOWN, KEY_S] or event.is_action_pressed("ui_down")
	var left := k in [KEY_LEFT, KEY_A] or event.is_action_pressed("ui_left")
	var right := k in [KEY_RIGHT, KEY_D] or event.is_action_pressed("ui_right")
	var ok := k in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE] or (pad != null and pad.button_index == JOY_BUTTON_A)
	var back := k == KEY_ESCAPE or (pad != null and pad.button_index == JOY_BUTTON_B)
	accept_event() # every key is the game's while it has focus (no focus moves, no bar shortcuts)
	match state:
		"menu", "difficulty", "highscores", "paused":
			_menu_key(up, down, left, right, ok, back, k)
		"nameentry":
			if back:
				_pending_score = {}
				_show_menu()
		"playing":
			if k in [KEY_P, KEY_SPACE] or back:
				_pause_game()
			elif k == KEY_R:
				_start_game()
			elif up:
				logic.steer(Vector2i(0, -1))
			elif down:
				logic.steer(Vector2i(0, 1))
			elif left:
				logic.steer(Vector2i(-1, 0))
			elif right:
				logic.steer(Vector2i(1, 0))


func _menu_key(up: bool, down: bool, left: bool, right: bool, ok: bool, back: bool, k: Key) -> void:
	if state == "paused":
		if k == KEY_P or (k == KEY_SPACE) or back:
			_resume()
			return
		if k == KEY_R:
			_start_game()
			return
		if (left or right) and _focus < 2:
			var s: HSlider = _sfx_slider if _focus == 0 else _music_slider
			s.value += 10 if right else -10
			return
	if state == "highscores" and back:
		_show_menu()
		return
	if state == "difficulty" and back:
		_show_menu()
		return
	if _items.is_empty():
		return
	var n := _items.size()
	if up or left:
		_focus = (_focus + n - 1) % n
		_highlight()
	elif down or right:
		_focus = (_focus + 1) % n
		_highlight()
	elif ok:
		var item: Control = _items[_focus]
		if item is Button:
			(item as Button).pressed.emit()


# ------------------------------------------------------------------ flow

func _start_game() -> void:
	_new_world()
	state = "playing"
	_tick_acc = 0.0
	_hide_overlay()
	_music.stream_paused = false
	_music.play()


func _pause_game() -> void:
	state = "paused"
	_open_panel(Color(0.04, 0.03, 0.1, 0.35))
	_heading("PAUSED", Color("ff4d6d"))
	_sfx_slider = _slider("SFX", _sfx_volume * 100.0, func(v: float): _sfx_volume = v / 100.0; _apply_volumes())
	_music_slider = _slider("Music", _music_volume * 40.0, func(v: float): _music_volume = v / 40.0; _apply_volumes())
	_items = [_sfx_slider, _music_slider, _button("Resume", _resume), _button("Quit to Title", _show_menu)]
	_hint("space to resume  ·  B to go back")
	_focus = 2
	_highlight()


func _resume() -> void:
	state = "playing"
	_hide_overlay()
	_music.stream_paused = false


func _game_over(reason: String) -> void:
	_play("death")
	_music.stop()
	state = "dying"
	_mats.head.emission = Color("7a0018")
	_mats.head.emission_energy_multiplier = 1.2
	_banner.hide()
	_banner_t = -1.0
	_open_panel(Color(0.04, 0.03, 0.1, 0.55))
	_heading("GAME OVER", Color("ff4d6d"))
	_sub(reason)
	get_tree().create_timer(1.0).timeout.connect(func():
		if state != "dying":
			return
		if _qualifies(logic.score):
			_pending_score = {"score": logic.score, "time": logic.total_s}
			_show_name_entry()
		else:
			_show_scores("GAME OVER", "%s — score %d · level %d" % [reason, logic.score, logic.level], "", "click anywhere to return to the title"))


func _show_menu() -> void:
	state = "menu"
	_music.stop()
	_open_panel(Color(0.04, 0.03, 0.1, 0.72))
	_heading("ISO SNAKE", Color("ff4d6d"), 52)
	var row := _row()
	_items = [_button("Start", _show_difficulty, row), _button("High Scores", func(): _show_scores(), row)]
	_hint("arrows / WASD to steer  ·  space or P to pause")
	_focus = 0
	_highlight()


func _show_difficulty() -> void:
	state = "difficulty"
	_open_panel(Color(0.04, 0.03, 0.1, 0.72))
	_heading("SELECT DIFFICULTY", Color("ff4d6d"), 40)
	var row := _row()
	var picks: Array = []
	for d: String in ["easy", "medium", "hard"]:
		picks.append(_button(d.capitalize(), func():
			logic.set_difficulty(d)
			_show_difficulty(), row))
	var desc := _sub(Logic.DIFFICULTIES[logic.difficulty].text)
	desc.name = "Desc"
	var row2 := _row()
	_items = picks + [_button("Back", _show_menu, row2), _button("Start Game", _start_game, row2)]
	for i in 3:
		if ["easy", "medium", "hard"][i] == logic.difficulty:
			(picks[i] as Button).set_meta("picked", true)
	_focus = 4
	_highlight()


func _show_scores(title := "HIGH SCORES", sub := "", newest := "", hint := "click anywhere to return") -> void:
	state = "highscores"
	_open_panel(Color(0.04, 0.03, 0.1, 0.72))
	_heading(title, Color("ff4d6d"), 40)
	if sub != "":
		_sub(sub)
	var list := _load_scores()
	var grid := GridContainer.new()
	grid.columns = 5
	grid.add_theme_constant_override("h_separation", int(_s(28)))
	grid.add_theme_constant_override("v_separation", int(_s(6)))
	for h: String in ["#", "NAME", "SCORE", "TIME", "DIFFICULTY"]:
		grid.add_child(_label(h, Color("7dffb2"), 13))
	if list.is_empty():
		var empty := _label("no scores yet", Color(1, 1, 1, 0.5), 17)
		_panel.add_child(grid)
		_panel.add_child(empty)
	else:
		for i in list.size():
			var e: Dictionary = list[i]
			var c := Color("7dffb2") if str(e.get("id", "")) == newest and newest != "" else Color.WHITE
			grid.add_child(_label(str(i + 1), Color("ffe14d"), 17))
			grid.add_child(_label(str(e.get("name", "")), c, 17))
			grid.add_child(_label(str(e.get("score", 0)), Color("ffe14d"), 17))
			grid.add_child(_label(_fmt(float(e.get("time", 0.0))), Color(1, 1, 1, 0.7), 17))
			grid.add_child(_label(str(e.get("diff", "-")), c, 17))
		_panel.add_child(grid)
	var row := _row()
	_items = [_button("Back", _show_menu, row), _button("Clear scores", func():
		_save_scores([])
		_show_scores(), row)]
	_hint(hint)
	_focus = 0
	_highlight()


func _show_name_entry() -> void:
	state = "nameentry"
	var rank := 1
	for e: Dictionary in _load_scores():
		if int(e.get("score", 0)) > int(_pending_score.score):
			rank += 1
	_open_panel(Color(0.04, 0.03, 0.1, 0.72))
	_heading("NEW HIGH SCORE", Color("7dffb2"), 40)
	_sub("Rank #%d — score %d" % [rank, _pending_score.score])
	var row := _row()
	_name_edit = LineEdit.new()
	_name_edit.max_length = 12
	_name_edit.placeholder_text = "your name"
	_name_edit.custom_minimum_size = Vector2(_s(220), 0)
	_name_edit.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_name_edit.add_theme_font_size_override("font_size", int(_s(18)))
	_name_edit.text = Scores.last_name()
	_name_edit.select_all()
	_name_edit.text_submitted.connect(func(_t: String): _submit_name())
	_name_edit.gui_input.connect(func(ev: InputEvent):
		var kk := ev as InputEventKey
		if kk and kk.pressed and kk.keycode == KEY_ESCAPE:
			_pending_score = {}
			_show_menu()
			grab_focus())
	row.add_child(_name_edit)
	_items = [_button("Save", _submit_name, row)]
	_hint("Enter to save  ·  click elsewhere to skip")
	_name_edit.grab_focus.call_deferred()


func _submit_name() -> void:
	if state != "nameentry" or _pending_score.is_empty():
		return
	var name_text := _name_edit.text.strip_edges()
	if name_text != "":
		Scores.remember_name(name_text)
	var entry := {"id": "%d-%d" % [Time.get_ticks_usec(), randi() % 100000], "name": name_text if name_text != "" else "YOU",
		"score": _pending_score.score, "time": _pending_score.time, "diff": logic.difficulty}
	var list := _load_scores()
	list.append(entry)
	_save_scores(list)
	_pending_score = {}
	var listed := _load_scores().any(func(e: Dictionary) -> bool: return e.get("id", "") == entry.id)
	grab_focus()
	if listed:
		_show_scores("HIGH SCORES", "", entry.id)
	else:
		_show_scores("GAME OVER", "score too low to place")


# ------------------------------------------------------------------ high scores

func _load_scores() -> Array:
	if not FileAccess.file_exists(_scores_path):
		return []
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(_scores_path))
	return parsed if parsed is Array else []


func _save_scores(list: Array) -> void:
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.get("score", 0)) > float(b.get("score", 0)))
	DirAccess.make_dir_recursive_absolute(_scores_path.get_base_dir())
	var f := FileAccess.open(_scores_path, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(list.slice(0, 10)))
		f.close()
	scores_changed.emit()


func _qualifies(s: int) -> bool:
	var list := _load_scores()
	return s > 0 and (list.size() < 10 or s > int(list.back().get("score", 0)))


# ------------------------------------------------------------------ HUD and panels

var _built_for := 0.0 # the height the open menu was sized for


func _s(px: float) -> float:
	return px * clampf((size.y if size.y > 0.0 else 700.0) / 900.0, 0.55, 1.6)


func _build_hud() -> void:
	var hud := VBoxContainer.new()
	hud.position = Vector2(22, 18)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(hud)
	_hud_score = _label("SCORE 0", Color("ffe14d"), 34)
	_hud_level = _label("", Color("7dffb2"), 18)
	_hud_hint = _label("arrows / WASD to steer  ·  space or P pause  ·  R restart", Color(1, 1, 1, 0.55), 13)
	for l: Label in [_hud_score, _hud_level, _hud_hint]:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.6))
		hud.add_child(l)
	_hud_score.name = "Score"
	_overlay = ColorRect.new()
	_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_overlay)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.add_child(center)
	_panel = VBoxContainer.new()
	_panel.alignment = BoxContainer.ALIGNMENT_CENTER
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_child(_panel)
	_banner = Label.new()
	_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_banner.hide()
	add_child(_banner)


func _on_resized() -> void:
	if _hud_score == null:
		return
	# Menus are sized for the area: built again when it changes (the first is built before the
	# host lays the game out).
	if size.y > 0.0 and absf(size.y - _built_for) > _built_for * 0.1:
		_built_for = size.y
		match state:
			"menu":
				_show_menu.call_deferred()
			"difficulty":
				_show_difficulty.call_deferred()
			"highscores":
				_show_scores.call_deferred()
	_hud_score.add_theme_font_size_override("font_size", int(_s(34)))
	_hud_level.add_theme_font_size_override("font_size", int(_s(18)))
	_hud_hint.add_theme_font_size_override("font_size", int(_s(13)))
	_banner.add_theme_font_size_override("font_size", int(_s(22)))
	_banner.offset_top = -_s(120)
	_banner.offset_bottom = -_s(30)


func _update_hud() -> void:
	_hud_score.text = "SCORE %d" % logic.score
	_hud_level.text = "LEVEL %d · ORBS %d/%d" % [logic.level, logic.orbs_eaten, logic.orbs_per_level]


func _show_banner(title: String, sub: String) -> void:
	_banner.text = "%s\n%s" % [title, sub]
	_banner.add_theme_color_override("font_color", Color("7dffb2"))
	_banner.modulate.a = 0.0
	_banner.show()
	_banner_t = 0.0


func _open_panel(dim: Color) -> void:
	_overlay.color = dim
	_overlay.show()
	for c in _panel.get_children():
		_panel.remove_child(c)
		c.queue_free()
	_panel.add_theme_constant_override("separation", int(_s(14)))
	_items = []


func _hide_overlay() -> void:
	_overlay.hide()
	_items = []


func _label(text: String, colour: Color, px: float) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", colour)
	l.add_theme_font_size_override("font_size", int(_s(px)))
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


func _heading(text: String, colour: Color, px := 40.0) -> void:
	_panel.add_child(_label(text, colour, px))


func _sub(text: String) -> Label:
	var l := _label(text, Color("ffe14d"), 20)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = minf(size.x * 0.8, _s(620))
	_panel.add_child(l)
	return l


func _hint(text: String) -> void:
	if text != "":
		_panel.add_child(_label(text, Color(1, 1, 1, 0.6), 14))


func _row() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", int(_s(14)))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(row)
	return row


func _button_style(active: bool, focused: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = VIOLET if active else Color("2a2050")
	sb.border_color = Color("a78bfa") if active or focused else VIOLET
	sb.set_border_width_all(2 if focused else 1)
	sb.set_corner_radius_all(int(_s(10)))
	sb.content_margin_left = _s(22)
	sb.content_margin_right = _s(22)
	sb.content_margin_top = _s(12)
	sb.content_margin_bottom = _s(12)
	return sb


func _button(text: String, on_press: Callable, parent: Control = null) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE # the keys stay with the game (its own menu focus)
	b.add_theme_font_size_override("font_size", int(_s(16)))
	b.add_theme_color_override("font_color", Color.WHITE)
	b.add_theme_stylebox_override("normal", _button_style(false, false))
	b.add_theme_stylebox_override("hover", _button_style(false, true))
	b.add_theme_stylebox_override("pressed", _button_style(true, true))
	b.pressed.connect(func():
		grab_focus()
		on_press.call())
	(parent if parent else _panel).add_child(b)
	return b


func _slider(label: String, value: float, changed: Callable) -> HSlider:
	var row := _row()
	var l := _label(label, Color(1, 1, 1, 0.8), 15)
	l.custom_minimum_size.x = _s(70)
	row.add_child(l)
	var s := HSlider.new()
	s.min_value = 0
	s.max_value = 100
	s.step = 1
	s.value = value
	s.focus_mode = Control.FOCUS_NONE
	s.custom_minimum_size = Vector2(_s(140), _s(20))
	s.value_changed.connect(changed)
	row.add_child(s)
	return s


## The keyboard's place: the focused button lit, a slider's row framed.
func _highlight() -> void:
	for i in _items.size():
		var item: Control = _items[i]
		var on := i == _focus
		if item is Button:
			var b := item as Button
			# The chosen difficulty stays lit; the keyboard's place adds the bright border.
			b.add_theme_stylebox_override("normal", _button_style(on or b.get_meta("picked", false), on))
		elif item is HSlider:
			(item.get_parent() as Control).modulate = Color(1, 1, 1) if on else Color(1, 1, 1, 0.65)


static func _fmt(seconds: float) -> String:
	return "%d:%04.1f" % [int(seconds / 60.0), fmod(seconds, 60.0)]


# ------------------------------------------------------------------ sound

func _build_audio() -> void:
	_music = AudioStreamPlayer.new()
	var stream: AudioStreamOggVorbis = load("res://pastimes/iso_snake/sounds/music.ogg")
	stream = stream.duplicate()
	stream.loop = true
	stream.loop_offset = MUSIC_LOOP_S
	_music.stream = stream
	add_child(_music)
	for n: String in ["munch", "door_open", "door_close", "death"]:
		var p := AudioStreamPlayer.new()
		p.stream = load("res://pastimes/iso_snake/sounds/%s.wav" % n)
		p.max_polyphony = 4
		add_child(p)
		_sfx[n] = p
	_apply_volumes()


func _apply_volumes() -> void:
	_music.volume_db = linear_to_db(maxf(_music_volume, 0.0001))
	for p: AudioStreamPlayer in _sfx.values():
		p.volume_db = linear_to_db(maxf(_sfx_volume, 0.0001))


func _play(n: String) -> void:
	if _active and _sfx.has(n):
		(_sfx[n] as AudioStreamPlayer).play()
