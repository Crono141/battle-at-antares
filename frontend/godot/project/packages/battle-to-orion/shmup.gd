extends Control
## The shmup pastime's view (WP6.10, work package 1: the core). The rules are shmup_logic.gd; this
## draws them, takes the pointer and the buttons, and keeps the pause rules. Design:
## notes/antares/pastimes.md, "The shmup".
## Its own package since WP6.12 (packages/battle-to-orion, listed by its pastimes.gd).
##
## The 4:3 area is the Hall of Fame frame's two figures (SCORE.LBX 0, columns 0-135 and 505-640)
## left and right, and the playfield between them (370x480 original pixels, a 3:4-ish portrait).
##
## Host API, as every pastime (pastimes.gd): pastime_pause(), pastime_active(on); and, optional:
## pastime_setup(art, snapshot) for the game's art and what the game lets it know (the player's
## colour and cruiser picture only, owner 2026-11-30), and pastime_holds_pointer(point): only
## leaving the area sideways pauses, not over the top or bottom (owner, 2026-11-30).

signal pastime_quit # Esc while paused: a host that can close the pastime does (the title's)
## A high score was saved (the title's Pastimes room refreshes its table).
signal scores_changed

const Logic := preload("shmup_logic.gd") # relative: the package folder
const Scores := preload("res://pastimes/scores.gd")
const GAME_ID := "shmup"
const FRAME_LBX := "SCORE.LBX"
const FRAME_SPLIT := 135.0 # the figures' columns end here (and start at 640 - 135)
const SHIP_LBX := "cmbtshp.lbx"
const SFX_LBX := "cmbtsfx.lbx"
const PLANET_LBX := "cmbtplnt.lbx"
const DEFAULT_PICTURE := 16 # the first cruiser picture (hull 2 * 8)
const PLAYER_COLORS := [
	Color(0.95, 0.20, 0.20), Color(1.0, 0.90, 0.20), Color(0.25, 0.85, 0.30), Color(0.78, 0.78, 0.82),
	Color(0.30, 0.50, 1.0), Color(0.62, 0.42, 0.25), Color(0.70, 0.30, 0.90), Color(1.0, 0.55, 0.15)]
const LASER := Color(1.0, 0.25, 0.2)
const SHIELD_GREEN := Color(0.3, 0.95, 0.4)
const ARMOR_GREY := Color(0.7, 0.72, 0.75)

var art: Node
var logic := Logic.new()
## menu, loading, playing, paused, nameentry (a high score: the name is typed), over
var state := "menu"
var _name_edit: LineEdit
var _placed := "" # the last saved entry's id, "" when the score didn't place
var _loading_t := 0.0
var _active := true
var _left_down := false
var _snapshot := {"color": 4, "picture": DEFAULT_PICTURE}
var _field: Control
var _effects: Array = [] # {type, pos, t, entry}
var _stars: Array = [] # [layer] -> Array of Vector3 (x, y, brightness)
var _nebula: NoiseTexture2D
var _planet := {} # {entry, x, y0, t0} one at a time, far behind
var _next_planet := 18.0
var _flash := 0.0 # the screen's red edge after a hit
var _font: Font


func _ready() -> void:
	focus_mode = Control.FOCUS_ALL
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	_font = get_theme_default_font()
	_field = Control.new()
	_field.name = "Field"
	_field.clip_contents = true
	_field.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_field.draw.connect(_draw_field)
	add_child(_field)
	resized.connect(_layout)
	focus_exited.connect(pastime_pause)
	_make_background()
	logic.setup(int(Time.get_ticks_usec()), int(_snapshot.color))
	_layout()


# ------------------------------------------------------------------ host API

## The game's art service and what the game may tell the shmup: {"color", "picture"} (the player's
## colour and newest cruiser picture; nothing else crosses over, owner 2026-11-30).
func pastime_setup(art_service: Node, snapshot: Dictionary) -> void:
	art = art_service
	if art and not art.loaded.is_connected(_on_art_loaded):
		art.loaded.connect(_on_art_loaded)
	for k in snapshot:
		_snapshot[k] = snapshot[k]
	logic.player_color = int(_snapshot.color)
	queue_redraw()


func pastime_pause() -> void:
	if state == "playing":
		_pause()


func pastime_active(on: bool) -> void:
	_active = on
	if not on:
		pastime_pause()


## The pointer is "in" anywhere above or below the area, as long as it is level with it: only
## leaving sideways pauses (the selector and the chat lie to the side, owner 2026-11-30).
func pastime_holds_pointer(point: Vector2) -> bool:
	var r := get_global_rect()
	return point.x >= r.position.x and point.x <= r.end.x


# ------------------------------------------------------------------ layout and art

func _layout() -> void:
	# The playfield keeps the logic's aspect, centred; the figures fill the sides.
	var h := size.y
	var w := minf(size.x, h * Logic.W / Logic.H)
	_field.position = Vector2((size.x - w) * 0.5, 0.0)
	_field.size = Vector2(w, h)
	if _name_edit != null and _name_edit.visible:
		_place_name_edit()
	queue_redraw()


func _field_scale() -> float:
	return _field.size.y / Logic.H


func _on_art_loaded(_key: String) -> void:
	queue_redraw()
	_field.queue_redraw()


func _make_background() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 1977
	_stars = []
	for layer in 3:
		var pts: Array = []
		for i in [70, 45, 22][layer]:
			pts.append(Vector3(rng.randf() * Logic.W, rng.randf() * Logic.H, rng.randf_range(0.35, 1.0)))
		_stars.append(pts)
	var noise := FastNoiseLite.new()
	noise.seed = 5
	noise.frequency = 0.006
	noise.fractal_octaves = 4
	var ramp := Gradient.new()
	ramp.set_color(0, Color(0, 0, 0, 0))
	ramp.set_color(1, Color(0.45, 0.25, 0.75, 0.55))
	ramp.add_point(0.55, Color(0, 0, 0, 0))
	ramp.add_point(0.8, Color(0.15, 0.35, 0.65, 0.35))
	_nebula = NoiseTexture2D.new()
	_nebula.width = 256
	_nebula.height = 512
	_nebula.seamless = true
	_nebula.color_ramp = ramp
	_nebula.noise = noise


## The figures beside the field: the two side columns of the Hall of Fame frame.
func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.02, 0.03))
	if art == null:
		return
	var s: Dictionary = art.sprite(FRAME_LBX, 0)
	if s.is_empty():
		return
	var tex: Texture2D = s.frames[0]
	var sc: float = s.scale
	var k := size.y / 480.0
	var side_w := _field.position.x
	if side_w <= 1.0:
		return
	# Left: the frame's left columns, right-aligned against the field; right likewise.
	var src_w := minf(FRAME_SPLIT, side_w / k)
	draw_texture_rect_region(tex, Rect2(side_w - src_w * k, 0, src_w * k, size.y),
		Rect2((FRAME_SPLIT - src_w) * sc, 0, src_w * sc, 480.0 * sc))
	var right_x := _field.position.x + _field.size.x
	draw_texture_rect_region(tex, Rect2(right_x, 0, src_w * k, size.y),
		Rect2((640.0 - FRAME_SPLIT) * sc, 0, src_w * sc, 480.0 * sc))


# ------------------------------------------------------------------ the loop

func _process(delta: float) -> void:
	if not _active or not is_visible_in_tree():
		return
	var k := _field_scale()
	if state == "loading":
		# Every picture the run needs is asked for before play (art.gd answers a frame or more
		# later); a slow answer doesn't hold the game up for more than a few seconds.
		_loading_t += delta
		if _art_ready() or _loading_t > 5.0:
			state = "playing"
	if state == "playing":
		logic.target = _field.get_local_mouse_position() / k
		# A press is the game's only while the button stays down (a release outside never lost).
		if _left_down and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
			_left_down = false
		logic.firing = _left_down
		logic.update(delta)
		_take_events()
		if logic.over:
			_left_down = false
			_game_over()
	for e: Dictionary in _effects:
		e.t += delta if state == "playing" else 0.0
	_effects = _effects.filter(func(e): return e.t < 1.2)
	_flash = maxf(0.0, _flash - delta * 2.5) if state == "playing" else _flash
	_field.queue_redraw()


func _take_events() -> void:
	for ev: Dictionary in logic.events:
		match ev.type:
			"explode":
				_effects.append({"type": "boom", "pos": ev.pos, "t": 0.0, "entry": 3 + int(ev.get("size", 0))})
			"player_die":
				_effects.append({"type": "boom", "pos": ev.pos, "t": 0.0, "entry": 4})
				_flash = 1.0
			"player_hit":
				_flash = maxf(_flash, 0.5)
			"hit":
				_effects.append({"type": "spark", "pos": ev.pos, "t": 0.0})
	logic.events.clear()


# ------------------------------------------------------------------ drawing the field

func _draw_field() -> void:
	var f := _field
	var k := _field_scale()
	if k < 0.1:
		return # not laid out yet
	f.draw_rect(Rect2(Vector2.ZERO, f.size), Color(0.0, 0.0, 0.02))
	_draw_space(k)
	if state != "menu":
		_draw_world(k)
	_draw_hud(k)
	_draw_overlay(k)


func _draw_space(k: float) -> void:
	var f := _field
	var sc := logic.scroll
	# The nebula, tiled down the field and scrolling slowly.
	if _nebula and _nebula.get_width() > 0:
		var tw := Logic.W * k
		var th := tw * 2.0
		var y := fposmod(sc * 0.35 * k, th) - th
		while y < f.size.y:
			f.draw_texture_rect(_nebula, Rect2(0, y, tw, th), false)
			y += th
	# A planet far behind now and then.
	if art and not _planet.is_empty():
		var py: float = float(_planet.y0) + (sc - float(_planet.s0)) * 0.5
		var s: Dictionary = art.sprite(PLANET_LBX, int(_planet.entry))
		if not s.is_empty():
			var box: Vector2 = s.size
			art.draw(f, PLANET_LBX, int(_planet.entry), 0, (Vector2(float(_planet.x), py) - box * 0.5) * k, k, Color(0.55, 0.55, 0.6))
		if py - 100.0 > Logic.H:
			_planet = {}
	if _planet.is_empty() and state == "playing" and logic.time > _next_planet:
		var climate := randi() % 10
		_planet = {"entry": climate * 6 + 2 + randi() % 3, "x": randf_range(60.0, Logic.W - 60.0), "y0": -90.0, "s0": sc}
		_next_planet = logic.time + randf_range(35.0, 60.0)
	# Three layers of stars.
	for layer in 3:
		var speed: float = [0.4, 1.0, 1.8][layer]
		var r: float = [0.6, 0.9, 1.3][layer] * k
		for p: Vector3 in _stars[layer]:
			var y := fposmod(p.y + sc * speed, Logic.H)
			f.draw_circle(Vector2(p.x, y) * k, r, Color(1, 1, 1, p.z))


func _draw_ship(lbx: String, entry: int, pos: Vector2, angle: float, k: float, modulate := Color.WHITE) -> bool:
	if art == null:
		return false
	var s: Dictionary = art.sprite(lbx, entry)
	if s.is_empty():
		return false
	# Combat ships face east in frames 0-3; 1-3 add the engines' flames and cycle (combat_view.gd).
	var frame := 1 + int(logic.time / 0.12) % 3 if s.frames.size() >= 4 else 0
	_field.draw_set_transform(pos * k, angle, Vector2(k, k))
	art.draw(_field, lbx, entry, frame, -(s.size as Vector2) * 0.5, 1.0, modulate)
	_field.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	return true


func _draw_world(k: float) -> void:
	var f := _field
	for e: Dictionary in logic.enemies:
		var entry := int(e.color) * 45 + int(e.picture)
		if not _draw_ship(SHIP_LBX, entry, e.pos, float(e.angle), k):
			f.draw_circle((e.pos as Vector2) * k, float(e.radius) * k, PLAYER_COLORS[int(e.color)])
	# The player's beam: bolts with a glow.
	for b: Dictionary in logic.bolts:
		var a: Vector2 = (b.pos as Vector2) * k
		var c := a + Vector2(0, Logic.BOLT_LENGTH * k)
		f.draw_line(a, c, Color(LASER, 0.35), 5.0 * k)
		f.draw_line(a, c, Color(1.0, 0.85, 0.8), 1.6 * k)
	var p: Dictionary = logic.player
	if p.alive:
		var blink: bool = p.invuln > 0.0 and int(logic.time * 12.0) % 2 == 0
		if not blink:
			var entry := int(_snapshot.color) * 45 + int(_snapshot.picture)
			if not _draw_ship(SHIP_LBX, entry, p.pos, -PI * 0.5, k):
				f.draw_circle((p.pos as Vector2) * k, 12.0 * k, PLAYER_COLORS[int(_snapshot.color)])
	# Effects: explosions (CMBTSFX 3-5) and hit sparks.
	for e: Dictionary in _effects:
		var at: Vector2 = e.pos
		if e.type == "spark":
			f.draw_circle(at * k, (2.5 - e.t * 10.0) * k, Color(1, 0.9, 0.6, clampf(1.0 - e.t * 5.0, 0, 1)))
			continue
		if art == null:
			continue
		var s: Dictionary = art.sprite(SFX_LBX, int(e.entry))
		if s.is_empty():
			continue
		var frame := int(e.t / 0.05)
		if frame >= s.frames.size():
			e.t = 9.0
			continue
		art.draw(f, SFX_LBX, int(e.entry), frame, (at - (s.size as Vector2) * 0.5) * k, k)
	# Enemy bullets last, on top: they must always be seen.
	for s: Dictionary in logic.shots:
		var at: Vector2 = (s.pos as Vector2) * k
		f.draw_circle(at, 4.0 * k, Color(1.0, 0.55, 0.1, 0.45))
		f.draw_circle(at, 2.0 * k, Color(1.0, 0.95, 0.8))
	if _flash > 0.0:
		var w := 6.0 * k
		var col := Color(1, 0.1, 0.05, _flash * 0.5)
		f.draw_rect(Rect2(0, 0, f.size.x, w), col)
		f.draw_rect(Rect2(0, f.size.y - w, f.size.x, w), col)
		f.draw_rect(Rect2(0, 0, w, f.size.y), col)
		f.draw_rect(Rect2(f.size.x - w, 0, w, f.size.y), col)


## The HUD, as the battle layouts (owner, 2026-11-30): score top left; shields (green) over armour
## (grey) lower centre, each shrinking from the outside toward the centre; lives as small ships and
## airstrikes as fireballs bottom right (the airstrike is work package 2).
func _draw_hud(k: float) -> void:
	var f := _field
	var fs := int(14.0 * k)
	f.draw_string(_font, Vector2(8, 8 + fs) * Vector2.ONE, "%07d" % logic.score, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(0.85, 0.95, 1.0))
	if state == "menu":
		return
	var p: Dictionary = logic.player
	var full_w := 120.0 * k * float(p.shield_max) / Logic.SHIELD_MAX # shield upgrades widen it
	var armor_w := 120.0 * k
	var cx := f.size.x * 0.5
	var y := f.size.y - 22.0 * k
	var bh := 5.0 * k
	_bar(Vector2(cx, y), full_w, bh, float(p.shield) / float(p.shield_max), SHIELD_GREEN)
	_bar(Vector2(cx, y + bh + 2.0 * k), armor_w, bh, float(p.armor) / float(p.armor_max), ARMOR_GREY)
	# Lives: small ships, bottom right.
	var entry := int(_snapshot.color) * 45 + int(_snapshot.picture)
	for i in logic.lives:
		var at := Vector2(Logic.W - 14.0 - float(i) * 18.0, Logic.H - 14.0)
		f.draw_set_transform(at * k, -PI * 0.5, Vector2(k, k) * 0.32)
		if art == null or not art.draw(f, SHIP_LBX, entry, 0, -Vector2(29.5, 30.0), 1.0):
			f.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
			f.draw_circle(at * k, 5.0 * k, PLAYER_COLORS[int(_snapshot.color)])
		f.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _bar(center: Vector2, width: float, height: float, fraction: float, color: Color) -> void:
	var f := _field
	f.draw_rect(Rect2(center.x - width * 0.5, center.y, width, height), Color(color, 0.18))
	var w := width * clampf(fraction, 0.0, 1.0)
	f.draw_rect(Rect2(center.x - w * 0.5, center.y, w, height), color)


func _draw_overlay(k: float) -> void:
	var lines: Array = []
	match state:
		"menu":
			lines = [["BATTLE TO ORION", 30], ["", 12], ["click to start", 16],
				["move: the mouse   fire: hold the left button", 11], ["pause: Space", 11]]
		"paused":
			lines = [["PAUSED", 30], ["click to resume", 15]]
		"loading":
			lines = [["", 30], ["loading", 15]]
		"nameentry":
			lines = [["GAME OVER", 30], ["score %d" % logic.score, 16], ["a high score!", 15], ["", 30], ["", 15],
				["Enter to save   Esc to skip", 11]]
		"over":
			lines = [["GAME OVER", 30], ["score %d" % logic.score, 16],
				["high score saved" if _placed != "" else "", 13], ["click to play again", 13]]
	if lines.is_empty():
		return
	var f := _field
	if state != "menu":
		f.draw_rect(Rect2(Vector2.ZERO, f.size), Color(0, 0, 0, 0.45))
	var y := f.size.y * 0.36
	for line: Array in lines:
		var fs := int(float(line[1]) * k)
		f.draw_string(_font, Vector2(0, y), str(line[0]), HORIZONTAL_ALIGNMENT_CENTER, f.size.x, fs, Color(0.9, 0.95, 1.0))
		y += fs * 1.5


# ------------------------------------------------------------------ input

func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb:
		if mb.pressed:
			if state == "nameentry":
				_name_edit.grab_focus() # the keys stay with the name
			else:
				grab_focus()
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				match state:
					"menu", "over":
						_start()
					"paused":
						_resume() # the click only resumes; it doesn't fire
					"playing":
						_left_down = true
			else:
				_left_down = false
		accept_event() # the right button too: the airstrike's (work package 2), never the galaxy's
		return
	var key := event as InputEventKey
	if key == null:
		return
	if key.ctrl_pressed or key.alt_pressed or key.meta_pressed:
		return # the window's own shortcuts
	accept_event() # every key is the game's while it has focus
	if not key.pressed or key.echo:
		return
	match key.keycode:
		KEY_SPACE, KEY_P:
			if state == "playing":
				_pause()
			elif state == "paused":
				_resume()
		KEY_ESCAPE:
			if state == "playing":
				_pause()
			elif state in ["paused", "menu", "over"]:
				pastime_quit.emit()


## The pictures a run uses: the player's ship, the enemy colour's frigates, the explosions.
func _needed_art() -> Array:
	var list: Array = [[SHIP_LBX, int(_snapshot.color) * 45 + int(_snapshot.picture)], [SFX_LBX, 3], [SFX_LBX, 4], [FRAME_LBX, 0]]
	for p in 8:
		list.append([SHIP_LBX, logic.enemy_color * 45 + p])
	return list


func _art_ready() -> bool:
	if art == null:
		return true
	for a: Array in _needed_art():
		art.sprite(str(a[0]), int(a[1])) # asks for it the first time
		if not art.settled(str(a[0]), int(a[1])):
			return false
	return true


## The run is over: a score good enough for the table asks for a name first.
func _game_over() -> void:
	_placed = ""
	if not Scores.qualifies(GAME_ID, logic.score):
		state = "over"
		return
	state = "nameentry"
	if _name_edit == null:
		_name_edit = LineEdit.new()
		_name_edit.name = "NameEntry"
		_name_edit.max_length = 12
		_name_edit.placeholder_text = "your name"
		_name_edit.alignment = HORIZONTAL_ALIGNMENT_CENTER
		_name_edit.text_submitted.connect(func(_t: String): _save_score(true))
		_name_edit.gui_input.connect(func(ev: InputEvent):
			var k := ev as InputEventKey
			if k and k.pressed and k.keycode == KEY_ESCAPE:
				_name_edit.accept_event()
				_save_score(false))
		_field.add_child(_name_edit)
	_name_edit.text = Scores.last_name()
	_place_name_edit()
	_name_edit.show()
	_name_edit.grab_focus.call_deferred()
	_name_edit.select_all.call_deferred()


func _place_name_edit() -> void:
	if _name_edit == null:
		return
	var k := _field_scale()
	_name_edit.add_theme_font_size_override("font_size", maxi(8, int(15 * k)))
	_name_edit.size = Vector2(180 * k, 0)
	_name_edit.reset_size()
	_name_edit.size.x = 180 * k
	# Under the "a high score!" line (_draw_overlay's rows from 36% down).
	_name_edit.position = Vector2((_field.size.x - _name_edit.size.x) * 0.5, _field.size.y * 0.36 + (30 + 16 + 15) * 1.5 * k)


## Enter saves the score under the typed name (or "YOU"); Esc skips it.
func _save_score(keep: bool) -> void:
	if state != "nameentry":
		return
	if keep:
		var typed := _name_edit.text.strip_edges()
		if typed != "":
			Scores.remember_name(typed)
		_placed = Scores.add(GAME_ID, {"name": typed if typed != "" else "YOU", "score": logic.score, "waves": logic.waves_spawned})
		scores_changed.emit()
	_name_edit.hide()
	state = "over"
	grab_focus()


func _start() -> void:
	logic.setup(int(Time.get_ticks_usec()), int(_snapshot.color))
	_loading_t = 0.0
	_effects.clear()
	_planet = {}
	_next_planet = 18.0
	_flash = 0.0
	_left_down = false
	state = "playing" if _art_ready() else "loading"


func _pause() -> void:
	state = "paused"
	_left_down = false
	logic.firing = false


func _resume() -> void:
	state = "playing"
	_left_down = false
