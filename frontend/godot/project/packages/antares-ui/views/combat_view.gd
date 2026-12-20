extends Control
## WP3.9b: tactical space combat as a native scene (mockup B4, canvas
## https://claude.ai/artifact/Da8ib6hDQUepddK6yxe4sm). It replaces the whole view while a battle
## runs, as the legacy combat screen replaces the galaxy.
##
## The battle itself is the game's legacy code (antares/combat_native.h): the "combat" snapshot
## brings the state after every step, and each decision for one of the player's ships is a
## "combat" request, answered with an action as JSON text ({"action": "move", "x": 12, "y": 30}).
##
## The field is the legacy grid (squares of 20 combat pixels; world units are combat pixels) under a
## free camera: wheel to zoom at the pointer, drag to pan. Ships turn smoothly to their facings
## (16 steps, counter-clockwise from east). Hovering a ship shows its shield glow and hull crescent
## (or every ship's, with "Always show health") and its card. Left click moves to a legal square,
## fires at an enemy, or picks your ship (initiative off); right click on the acting ship opens the
## order ring (Wait, Done, Retreat, Board, Scan, Self-destruct), elsewhere it turns to face.

signal opened
signal closed
## A right click on a part in the scan: its help record (frontend.gd show_help, as the design panel's).
signal help_requested(topic: int, at: Control)

const SQUARE := 20.0
const MIN_ZOOM := 0.3
const MAX_ZOOM := 3.0
## One wheel notch, and the zoom a trackpad's notch of two-finger scroll asks for: the same factor
## for both, so the gesture cannot drift from the wheel (owner, 2026-11-26: on a MacBook the battle
## could only be zoomed with a wheel).
const WHEEL_NOTCH_ZOOM := 1.12
## The pan delta (a trackpad's two-finger scroll, `InputEventPanGesture`) that counts as one notch,
## as the galaxy map's `PAN_NOTCH_DELTA`.
const PAN_NOTCH_DELTA := 25.0
const SHIELD_SHADER := preload("combat_shield.gdshader")
const LEADER_STAR := preload("leader_star.gd")
const BeamDraw := preload("beam_draw.gd")
const Themes := preload("../themes.gd")
const Globe := preload("../galaxy/globe.gd")
const BeamVolley := preload("beam_volley.gd")
const Weld := preload("frame_weld.gd")
const PLAYER_COLORS := [
	Color(0.95, 0.20, 0.20), Color(1.0, 0.90, 0.20), Color(0.25, 0.85, 0.30), Color(0.78, 0.78, 0.82),
	Color(0.30, 0.50, 1.0), Color(0.62, 0.42, 0.25), Color(0.70, 0.30, 0.90), Color(1.0, 0.55, 0.15)]
const MONSTER_COLOR := Color(0.72, 0.76, 0.84)
const AMBER := Color(0.95, 0.70, 0.24)
const FIRE := Color(1.0, 0.48, 0.29)
const FIRE_AIM := Color(0.40, 0.90, 0.45) # the acting ship can fire at the hovered enemy
const MINE_AIM := Color(0.38, 0.66, 1.0) # the player's missile, torpedo or fighter stack heading for its target
const ENEMY_AIM := Color(1.0, 0.27, 0.22) # an enemy stack heading for its target
const ARMOR_COLOR := Color(0.79, 0.84, 0.92)
const STRUCTURE_COLOR := Color(0.94, 0.42, 0.42)
const SYSTEMS_COLOR := Color(0.95, 0.83, 0.42)
const TRACK_COLOR := Color(0.24, 0.29, 0.38, 0.75)
const SETTINGS := "user://antares-ui.cfg"
const ANIM_TIME := 0.12 # a ship's engine frames (1 to 3 of its facing)

var art: Node # art.gd
var game: AntaresGame
var dialog_open: Callable # the frontend: a dialog is up over the battle (it has the keys)

var state := {}
var _ships := {} # combat index -> {sprite: Sprite2D, shown: Vector2, angle: float}
var _request_id := -1
var _zoom := 1.4
var _cam := Vector2(810, 680)
var _cam_goal := Vector2.INF
var _zoom_goal := -1.0 # the zoom the camera eases to (-1: none)
# The camera frames an enemy's beam (owner 2026-11-22): the effect waits until it is in place.
const GYRO_SPIN_S := 1.0 / 60.0 # one facing of the gyro spin a refresh
const FRAMED_KINDS := ["beam", "stasis", "tractor", "plasma_web", "stellar", "black_hole", "absorber", "gyro"]
const FRAME_MARGIN := 110.0 # screen pixels between the framed ships and the clear area's edges (a constant)
const FRAME_WAIT_MAX := 2.5 # seconds the effect waits for the camera at most (a safety: it waits until the camera settles)
var _art_hold := 0.0 # > 0: a volley waits for its flashes' art (seconds waited + a tiny bit)
var _art_wait: Array = [] # [name, entry] the waiting volley needs
const ART_WAIT_MAX := 1.0
# A framing glides over the galaxy's flight time (Options' SYSTEM ZOOM; owner 2026-11-22: the
# camera's speed preference), eased in and out; 0 cuts.
var _frame := {} # {from_cam, to_cam, from_zoom, to_zoom, t, dur} while the camera frames
var _cam_hold := 0.0 # > 0: the effect waits for the camera (seconds waited so far + a tiny bit)
var _hover_ship := -1
var _hover_missile := -1 # a missile or fighter stack under the pointer, either side's (its "i")
var _lit_stack := -1 # the enemy stack the weapon rows are lit for
var _hover_square := Vector2i(-1, -1)
var _always_health := false
var _alt_held := false
var _aim_animating := false # chevrons or move dashes are running: the marks redraw every frame
var _drag_from := Vector2.INF
var _dragged := false
var _anim_clock := 0.0
var _anim_frame := 0
var _last_acting := -1
var _menu_ship := -1
var _menu_at := Vector2.ZERO # the ring's centre (world): where the right button was held
var _hold_from := Vector2.INF # a right press on the field, still held (screen)
var _hold_ms := 0
var _hold_opened := false # the ring opened under this press: its release picks
const HOLD_MS := 300 # how long a right press is held to open the ring (owner 2026-11-24)
var _menu_hover := -1
var _menu_confirm := ""
var _toast_time := 0.0
var _opened := false
var _legal := {} # x * 1000 + y (int) -> true: JSON numbers arrive as floats, which Array.has() won't match
var _order := {} # ships still to act this round (int)
## WP3.9c: effects playing (beams, sparks, explosions, damage numbers, shield flashes), each
## {kind, t (seconds since start), life, ...}; drawn over the ships, dropped when done.
var _effects: Array = []
# WP3.9d: the effect the engine is waiting for ("animate" request): {id, t, dur}; empty when none.
var _animating := {}
var _animating_waits_capture := -1 # the capture the current animation waits for (not loaded yet)
var _capture_asked_at := 0
var animated := {} # effects played, by kind (the smoke reports them)
var framed := 0 # enemy fire the camera framed (the smoke reports it)
var art_late := {} # volley art ("name/entry") not there when a tick first wanted it (the smoke reports it)
var art_drawn := {} # volley art drawn at least once
var _native_volleys := false # volleys play natively: shield hits are theirs, not the 3.9c arcs
const SHIELD_BASE_ROT := [0, 1, 2, 3, 4, 3, 2, 1, 0, 1, 2, 3, 4, 3, 2, 1] # BEAMS::Rot_To_Base_Rot
const SHIELD_ROT_METHOD := [0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 3, 3, 3, 3] # BEAMS::Rot_To_Rot_Method
const SHIELD_ART := "beams.lbx!shield" # glass kept as the shield's tint (sprites.cpp)
var _warned_fragments := false # a volley's non-recipe colours were missing (warned once)
var smoke_hold := false # the smoke freezes effects and the awaited animation to shoot chosen ticks
# Spike 3.9: volleys arrive captured from the legacy drawing (sprite "capture", entry); they carry
# legacy's own damage numbers and shield hits, so the state-diff ones are left out.
var _captures_seen := false
const CAPTURE_FRAME_TIME := 0.06 # legacy's measured pace (ms per frame of the beam loop: ~60)
const MOVE_STEP_TIME := 0.012 # seconds per legacy move step (2 px); tuned with the ships (3.9f)
const TURN_STEP_TIME := 0.05 # seconds per 22.5 degree facing step
# Ship movement speed (owner 2026-11-21: "no options for ship movement speed yet"): the battle's
# Moves button, saved as [combat] move_speed; scales moves and turns (not weapons: their pace is
# the original's).
# Owner 2026-11-22: "the speeds are slow overall": Slow is the old Normal, Normal the old Fast,
# Fast twice Normal.
const MOVE_SPEEDS := [["Slow", 1.0], ["Normal", 0.5], ["Fast", 0.25], ["Instant", 0.0]]
## The battle camera's flight time; -1 follows the galaxy's (the main Options' system zoom).
const CAMERA_SPEEDS := [["Galaxy", -1.0], ["Slow", 1.5], ["Normal", 1.0], ["Fast", 0.5], ["Instant", 0.0]]
var _move_speed := 1 # index in MOVE_SPEEDS
# Scan (owner 2026-11-21): the original's read-only view of any ship (Display_Combat_View_Ship).
var _scan_mode := false # armed: the next click on a ship scans it
var _scan_ship := -1 # the ship the scan panel shows, or -1
var _scan_panel: PanelContainer
var _scan_title: Label
var _scan_sub: Label
var _scan_bars: Control
var _scan_body: VBoxContainer

var _world: Node2D
var _backdrop: Node2D
var _ship_layer: Node2D
var _marks: Node2D
var _under: Node2D # effects drawn under the ships (the near half of a retreat portal, item 54)
# WP3.9 stage 1: native beam strands, on their own layer (the strand edge shader), under the
# muzzle flashes and hit flares drawn on _marks.
var _beams: Node2D
var _menu: Control
var _top_left: PanelContainer
var _round_label: Label
## WP6.4 (owner 2026-11-29): whose turn it is, under the round, in the acting side's colour.
var _turn_label: Label
## A hotseat battle between two players (owner 2026-11-29): when the other player's turn begins the
## battlefield is covered until they take the seat and click (Options: Hotseat hand-over).
var _handover_on := true
var _handover_viewer := -1 # the player the field was last handed to
var _handover: Control
var _handover_title: Label
var _handover_text: Label
var _round_margin: MarginContainer
var _strength_mine: ColorRect
var _strength_theirs: ColorRect
var _strength_label: Label
var _health_toggle: Button
var _auto_button: Button
var _missile_button: Button
var _warn_panel: PanelContainer
var _warn_label: Label
var _warn_anim := 0.0 # 0 hidden behind the buttons, 1 out
var last_error := "" # the last request's refusal (smoke)
var _board_mode := false # BOARD on the ring: the next click on an enemy ship boards it
var _board_target := -1
var _board_panel: PanelContainer
var _last_missile_warning := 0 # 0 none, 1 the game's warning, 2 the torpedo hint
var _torpedo_squares := {} # x * 1000 + y -> the move there runs into a torpedo (the state's)
var _timeline: PanelContainer
var _timeline_row: HBoxContainer
var _strip: PanelContainer
var _strip_name: Label
var _strip_bars: Control
var _strip_info: Label
var _weapon_chips := {} # slot -> chip
var _strip_weapons: HBoxContainer
var _wp_left: Button # the weapons' scroll arrows: only while they don't all fit
var _wp_right: Button
var _actions: HBoxContainer
var _top_right: Control # the pocket under the initiative bar: Show Health and the move speed
var _bottom: Control # the actions row (Wait, Done, End turn, Auto), framed with the weapons in one bottom pocket
var _strip_row: Control # the acting ship and its weapons (hidden when the acting ship isn't the player's)
var _round_number: Label
var _tl_scroll: ScrollContainer
var _tl_dragged := false
var _scroll_goal := {} # ScrollContainer -> the horizontal scroll it eases to (smooth scrolling)
var _wp_scroll: ScrollContainer # the acting ship's weapons (scrolls when more than fit)
var _wp_press := Vector2.INF # where a press on the weapons began (a drag scrolls, a click toggles)
var _wp_dragged := false
var _chip_hover := -1 # the ship whose initiative chip is under the pointer (hovers it as on the field)
var _options_tab: PanelContainer # the Options button, framed under the initiative bar
var _options_panel: PanelContainer # its flyout
var _show_grid := false
var _always_moves := false
var _camera_follow := true # Options: the camera frames the enemy's moves and shots
var _starfield: Control
var _scan_scroll: ScrollContainer
var _tl_acting := -2 # the acting ship the bar was last scrolled for
## The theme's screen frame and its joints (frontend.gd sets them, as for the galaxy).
var frame_style: StyleBox
var tee := {}
var _frame_overlay: Control
var _wait_button: Button
var _done_button: Button
## The ring's other orders as buttons on the main display too (owner, 2026-12-15): order -> Button,
## for the acting ship. Clear Field: a second row; Bridge: the grid four wide; Command Console:
## the column, smaller, with Self-Destruct under the ship's bars.
const ORDERS := ["retreat", "board", "scan", "self_destruct"]
const ORDER_TEXT := {"retreat": "Retreat", "board": "Board", "scan": "Scan", "self_destruct": "Self-Destruct"}
const ORDER_TIPS := {"retreat": "The acting ship heads for the field's edge to leave the battle (key: R)",
	"board": "Board an enemy ship with the acting ship's marines: then click the target",
	"scan": "Scan a ship: then click it (key: S)", "self_destruct": "Destroy the acting ship (click twice)"}
var _order_buttons := {}
var _orders_row: HBoxContainer # Clear Field's second row
var _actions_rows: VBoxContainer # Clear Field: the main row and the orders' row
var _destruct_slot: VBoxContainer # Command Console: under the ship's bars
var _destruct_armed := false # Self-Destruct clicked once: the next click confirms
var _end_button: Button
var _card: PanelContainer
var _card_title: Label
var _card_box: VBoxContainer
var _card_held := -1 # Command Console: the ship its hover area last showed
var _card_body: Label
var _card_bars: Control
var _card_fire: Label
var _toast: Label

const MENU_INNER := 34.0 # the ring's hole (screen pixels): a release there keeps it open
const MENU_ITEMS := ["wait", "done", "retreat", "board", "scan", "self_destruct"]
const MENU_LABELS := {"wait": "WAIT", "done": "DONE", "retreat": "RETREAT", "board": "BOARD", "scan": "SCAN",
	"self_destruct": "SELF-\nDESTRUCT"}


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL
	clip_contents = true
	_always_health = _load_setting("always_show_health", false)
	_handover_on = _load_setting("hotseat_handover", true)
	# Opaque: the backdrop art's black is see-through, and the hidden legacy combat page is below.
	var base := ColorRect.new()
	base.color = Color(0.0, 0.0, 0.0)
	base.mouse_filter = Control.MOUSE_FILTER_IGNORE
	base.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(base)
	# The galaxy's parallax starfield behind the battle's cloud art (owner 2026-11-22).
	_starfield = Control.new()
	_starfield.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_starfield.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_starfield.draw.connect(_draw_starfield)
	add_child(_starfield)
	_show_grid = bool(_load_setting("show_grid", false))
	_always_moves = bool(_load_setting("always_show_moves", false))
	_camera_follow = bool(_load_setting("camera_follow", true))
	_world = Node2D.new()
	add_child(_world)
	_backdrop = Node2D.new()
	# The cloud art adds onto the starfield, so the stars show through its dark parts.
	var add := CanvasItemMaterial.new()
	add.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	_backdrop.material = add
	_backdrop.draw.connect(_draw_backdrop)
	_world.add_child(_backdrop)
	_under = Node2D.new()
	_under.draw.connect(_draw_under)
	_world.add_child(_under)
	_ship_layer = Node2D.new()
	_world.add_child(_ship_layer)
	_beams = Node2D.new()
	_beams.material = BeamDraw.edge_material()
	_beams.texture_filter = BeamDraw.TEXTURE_FILTER
	_beams.draw.connect(_draw_beams)
	_world.add_child(_beams)
	_marks = Node2D.new()
	_marks.draw.connect(_draw_marks)
	_world.add_child(_marks)
	_build_hud()
	_build_bridge()
	_build_console()
	# Their pockets under the hover card and the screen frame (owner 2026-11-24: the frame's bars
	# ran under the docked pockets, so their outer borders were missing).
	for pocket: Control in [_bridge_card, _minimap, _console, _fleets_panel, _log_panel]:
		move_child(pocket, _card.get_index())
	_battle_layout = String(_load_setting("layout", "clear"))
	if not LAYOUT_NAMES.has(_battle_layout):
		_battle_layout = "clear"
	_apply_battle_layout()
	resized.connect(func():
		if not state.is_empty():
			_refresh_timeline())
	hide()
	if art != null:
		art.loaded.connect(func(_key: String):
			if visible:
				_refresh_timeline()
				_refresh_strip()
				for index in _ships.keys():
					_apply_texture(index))


# ---- State ----

func is_open() -> bool:
	return visible


## The "combat" snapshot (and each request's scene_state): the battle after a step.
func show_state(st: Dictionary) -> void:
	if not bool(st.get("active", false)):
		# A battle that still waits on this view (an order asked for, an effect playing) is running:
		# this is the previous battle's last snapshot, handed over after the new battle's first
		# request (the host passes requests before snapshots in a frame). Closing dropped the request,
		# and the battle froze with every button dead (Reddit report 2026-12-01). The rules end a
		# battle only once its requests are answered, so a real end never comes while one waits.
		if _request_id >= 0 or not _animating.is_empty():
			print("combat: ignored a stale battle end (request %d waiting, animating %s)" % [_request_id, not _animating.is_empty()])
			return
		close()
		return
	if not state.is_empty():
		_diff_effects(state, st)
	state = st
	for missile: Dictionary in st.get("missiles", []):
		_last_missiles[int(missile.get("i", -1))] = missile
	_legal.clear()
	for code in st.get("legal", []):
		_legal[int(code)] = true
	_torpedo_squares.clear()
	for code in st.get("torpedo_squares", []):
		_torpedo_squares[int(code)] = true
	_order.clear()
	for index in st.get("order", []):
		_order[int(index)] = true
	if not visible:
		_open()
	_sync_ships()
	_refresh_hud()
	_marks.queue_redraw()
	_under.queue_redraw()


## A decision for one of the player's ships.
func on_request(id: int, request: Dictionary) -> void:
	_request_id = id
	var st: Dictionary = request.get("scene_state", {})
	if not st.is_empty():
		show_state(st)
	last_error = String(request.get("error", ""))
	if request.has("error"):
		var error := String(request.error)
		if error.begins_with("board:ok"):
			_show_board_popup(_board_target, int(error.get_slice(" ", 1)))
		else:
			_show_toast(error)
	var acting := int(state.get("ship", -1))
	if acting != _last_acting:
		_last_acting = acting
		var ship := _ship(acting)
		if not ship.is_empty() and _camera_follow and not _on_screen(_center(ship)) and not _unseen(acting): # item 98
			_cam_goal = _center(ship) # not with the camera follow off (owner, 2026-12-17: it still jumped to a new ship)
	_refresh_hud()
	_marks.queue_redraw()
	_under.queue_redraw()
	grab_focus()
	_maybe_hand_over()


## A two-player hotseat battle (state "hotseat_versus"): the other player's turn starts behind a
## cover naming them, unless their side is on Auto or the option is off.
func _maybe_hand_over() -> void:
	if not _handover_on or not bool(state.get("hotseat_versus", false)):
		return
	var viewer := int(state.get("player", -1))
	if viewer == _handover_viewer:
		return
	_handover_viewer = viewer
	if _auto_mine():
		return
	if _handover == null:
		_build_handover()
	var acting := _ship(int(state.get("ship", -1)))
	var race := _side_name(viewer)
	_handover_title.text = "%s's turn" % race
	_handover_title.add_theme_color_override("font_color", _color(acting) if not acting.is_empty() else TEXT)
	_handover_text.text = "Pass the seat to the %s player, then continue." % race
	_handover.move_to_front()
	_handover.show()
	(_handover.find_child("Continue", true, false) as Button).grab_focus()


func _build_handover() -> void:
	_handover = Control.new()
	_handover.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_handover.mouse_filter = Control.MOUSE_FILTER_STOP
	var shade := ColorRect.new()
	shade.color = Color(0.02, 0.03, 0.05)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_handover.add_child(shade)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_handover.add_child(center)
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"Pane"
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	panel.add_child(box)
	_handover_title = Label.new()
	_handover_title.theme_type_variation = &"Heading"
	_handover_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_handover_title)
	_handover_text = Label.new()
	_handover_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_handover_text)
	var go := Button.new()
	go.name = "Continue"
	go.text = "CONTINUE"
	go.custom_minimum_size = Vector2(200, 42)
	go.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	go.pressed.connect(close_handover)
	box.add_child(go)
	add_child(_handover)


func close_handover() -> void:
	if _handover != null:
		_handover.hide()
	grab_focus()


func handover_shown() -> bool:
	return _handover != null and _handover.visible


## WP3.9d: an effect the rules wait for (combat_native.cpp, "animate" requests): plays it, then
## answers. One at a time: the engine posts the next only after this answer.
func on_animate(id: int, request: Dictionary) -> void:
	if not _animating.is_empty():
		_finish_animation() # cannot happen (the engine waits), but never leave one unanswered
	var event: Dictionary = request.get("event", {})
	var st: Dictionary = request.get("scene_state", {})
	var dur := 0.0
	var event_kind := String(event.get("kind", ""))
	animated[event_kind] = int(animated.get(event_kind, 0)) + 1
	_log_event(event)
	if event.has("capture"):
		_captures_seen = true # before the state: its damage and shield hits are in the capture
	if not st.is_empty():
		show_state(st)
	if visible:
		_frame_enemy_fire(event)
		var index := int(event.get("ship", -1))
		match String(event.get("kind", "")):
			"move":
				var ship := _ship(index)
				if _ships.has(index) and not ship.is_empty():
					var off := _center(ship) - Vector2(float(ship.get("x", 0)), float(ship.get("y", 0))) * 20.0
					dur = float(event.get("steps", 1)) * MOVE_STEP_TIME * _move_factor()
					var e: Dictionary = _ships[index]
					var p0 := Vector2(float(event.get("x0", 0)), float(event.get("y0", 0))) + off
					# Continue from where the ship is shown when the segment follows the last one.
					if e.shown.distance_to(p0) < 30.0:
						p0 = e.shown
					e.motion = {"p0": p0, "p1": Vector2(float(event.get("x1", 0)), float(event.get("y1", 0))) + off, "t": 0.0, "dur": dur}
			"turn":
				dur = float(event.get("steps", 1)) * TURN_STEP_TIME * _move_factor()
			"beam":
				if event.has("capture"):
					_captures_seen = true
					var cap: Dictionary = event.capture
					var entry := int(cap.get("entry", 0))
					art.sprite("capture", entry) # asked now; played once it has arrived
					_effects.append({"kind": "capture", "t": 0.0, "life": float(cap.get("frames", 1)) * CAPTURE_FRAME_TIME,
						"entry": entry, "at": Vector2(float(cap.get("x", 0)), float(cap.get("y", 0))), "frames": int(cap.get("frames", 1)),
						"waiting": true})
					dur = float(cap.get("frames", 1)) * CAPTURE_FRAME_TIME
					_animating_waits_capture = entry
					_capture_asked_at = Time.get_ticks_msec()
				else:
					dur = play_event(event)
			"destroyed":
				dur = _play_death(event) # the rules wait while it plays, as Destroy_Ship_FX
			# The specials as the original draws them (combat graphics, owner 2026-11-22).
			"stasis", "tractor", "plasma_web", "stellar", "black_hole", "fighters", "bombs", "gyro", "blast", "retreat", "lightning", "anti_missile", "missile_kill", "teleport", "cloak":
				dur = _play_special(event) # combat graphics (owner 2026-11-22), combat-effects-legacy.md
			"absorber":
				dur = 0.0 # drawn as its beam volley (weapon 46, the beam event before it)
			"missiles_step":
				dur = 0.055 # one legacy frame: the missiles' positions are in the state
			"missile_launch":
				# Missile_Launch_FX's sound (the event carries it; pitch as Pitch_Bend_Sound).
				if game != null and int(event.get("sound", -1)) >= 0:
					game.play_game_sound(int(event.sound), -1, int(event.get("pitch", 0)))
				dur = 0.25
			"missile_arrive", "damage":
				dur = 0.25
			_:
				dur = 0.0
	_animating = {"id": id, "t": 0.0, "dur": dur, "since": Time.get_ticks_msec(), "kind": event_kind}
	if dur <= 0.0:
		_finish_animation()


## The battlefield area the HUD leaves clear (screen pixels): under the Options tab, above the
## buttons' tab.
func _clear_area() -> Rect2:
	var top := 0.0
	var bottom := size.y
	if _options_tab != null:
		top = _options_tab.get_rect().end.y + 12.0
	if _bottom != null:
		bottom = _bottom.get_rect().position.y - 12.0
	var left := 24.0
	var right_edge := size.x - 24.0
	if _bridge() and _minimap != null:
		left = _minimap.get_rect().end.x + 12.0 # the card, the buttons and the minimap down the left
		bottom = size.y - 24.0
	if _console_mode() and _console != null:
		bottom = _console.get_rect().position.y - 12.0
		right_edge = _fleets_panel.get_rect().position.x - 12.0
	return Rect2(Vector2(left, top), Vector2(right_edge - left, maxf(bottom - top, 100.0)))


## The camera frames the action (owner 2026-11-22) on the enemy's turn and on the player's while
## Auto plays: a move (the ship's from and to), then each beam or beam-like special (shooter and
## target). Each gets its own zoom, in or out, and centre: the ships sit FRAME_MARGIN screen pixels
## inside the area the HUD leaves clear. The effect (and a move's motion) waits until the camera is
## there. Missiles, torpedoes and fighters don't need it.
func _frame_enemy_fire(event: Dictionary) -> void:
	if not _camera_follow:
		return # the player's choice (owner 2026-11-22: some hate the camera taken over)
	var kind := String(event.get("kind", ""))
	var points: Array = []
	var radius := 0.0
	var actor := -1
	if kind == "move":
		actor = int(event.get("ship", -1))
		var ship := _ship(actor)
		if not _alive(ship) or not _ships.has(actor) or _unseen(actor): # item 98: an unseen phased ship's move
			return
		var off := _center(ship) - Vector2(float(ship.get("x", 0)), float(ship.get("y", 0))) * 20.0
		points = [Vector2(float(event.get("x0", 0)), float(event.get("y0", 0))) + off, Vector2(float(event.get("x1", 0)), float(event.get("y1", 0))) + off]
		radius = _radius(actor)
	elif FRAMED_KINDS.has(kind):
		actor = int(event.get("from", -1))
		if not _ships.has(actor):
			return
		var to := int(event.get("to", -1))
		points = [_ships[actor].shown]
		radius = _radius(actor)
		if bool(event.get("missile", false)):
			points.append(Vector2(float(event.get("tx", 0)), float(event.get("ty", 0))))
		elif _ships.has(to):
			points.append(_ships[to].shown)
			radius = maxf(radius, _radius(to))
		else:
			return
	else:
		return
	var who := _ship(actor)
	# The player's own ships only while Auto plays them.
	if not _alive(who) or (_mine(who) and int(state.get("auto", 0)) == 0):
		return
	var box := Rect2(points[0], Vector2.ZERO)
	for point: Vector2 in points:
		box = box.expand(point)
	box = box.grow(radius)
	var area := _clear_area()
	# Owner 2026-11-22: when the shooter and the target (each whole ship) are already in view, in
	# the area the HUD leaves clear, the camera stays where it is.
	# Only when the view isn't much further out than the framing would be: zoomed far out every ship
	# is "in view", and the camera stopped following (owner 2026-11-22).
	var room0 := area.size - Vector2(2.0 * FRAME_MARGIN, 2.0 * FRAME_MARGIN)
	var want := clampf(minf(room0.x / maxf(box.size.x, 1.0), room0.y / maxf(box.size.y, 1.0)), MIN_ZOOM, MAX_ZOOM)
	if _frame.is_empty() and _cam_goal == Vector2.INF and _zoom_goal < 0.0 and _zoom >= want * 0.6:
		var seen := Rect2(_to_screen(box.position), Vector2.ZERO).expand(_to_screen(box.end))
		if area.encloses(seen):
			return
	var room := area.size - Vector2(2.0 * FRAME_MARGIN, 2.0 * FRAME_MARGIN)
	var fit := minf(room.x / maxf(box.size.x, 1.0), room.y / maxf(box.size.y, 1.0))
	var zoom := clampf(fit, MIN_ZOOM, MAX_ZOOM)
	var cam := box.get_center() - (area.get_center() - size / 2.0) / zoom
	if _cam.distance_to(cam) * zoom < 2.0 and absf(zoom - _zoom) < 0.01:
		return # already framed so
	framed += 1
	_cam_goal = Vector2.INF
	_zoom_goal = -1.0
	var dur := _camera_time() * (0.5 if _speedx2() else 1.0)
	if dur <= 0.0:
		_cam = cam
		_zoom = zoom
		return
	_frame = {"from_cam": _cam, "to_cam": cam, "from_zoom": _zoom, "to_zoom": zoom, "t": 0.0, "dur": dur}
	_cam_hold = 0.0001


const PLACEHOLDER_COLORS := {"stasis": Color(0.6, 0.85, 1.0), "tractor": Color(0.5, 0.7, 1.0), "plasma_web": Color(0.5, 1.0, 0.5),
	"stellar": Color(1.0, 1.0, 1.0), "black_hole": Color(0.6, 0.3, 0.9), "absorber": Color(1.0, 0.6, 0.9), "fighters": Color(1.0, 0.9, 0.5),
	"bombs": Color(1.0, 0.55, 0.3)}


## The camera's flight time (0 is Instant): the battle's CAMERA SPEED, else the main Options'
## system zoom. Read from the settings at most twice a second (and at once after a change here),
## so a change made during the battle shows on the next move.
var _camera_time_value := 1.0
var _camera_time_read := -1.0


func _camera_time() -> float:
	var now := Time.get_ticks_msec() / 1000.0
	if _camera_time_read < 0.0 or now - _camera_time_read > 0.5:
		_camera_time_read = now
		var own := float(_load_setting("camera_time", -1.0))
		_camera_time_value = own if own >= 0.0 else Themes.saved_flight_time(1.0)
	return _camera_time_value


## A special's stand-in: one line from the shooter (or a fighter stack's point) to the target.
func _placeholder_line(event: Dictionary) -> float:
	var kind := String(event.get("kind", ""))
	var from := int(event.get("from", -1))
	var to := int(event.get("to", -1))
	var point := Vector2(float(event.get("x", 0)), float(event.get("y", 0)))
	if kind == "fighters":
		from = -1
	_effects.append({"kind": "shot", "t": 0.0, "life": 0.5, "from": from, "to": to, "missile": false, "point": point,
		"jitter": Vector2.ZERO, "color": PLACEHOLDER_COLORS.get(kind, AMBER), "projectile": false, "from_point": point})
	return 0.5


func _finish_animation() -> void:
	var id := int(_animating.get("id", -1))
	_animating = {}
	for e: Dictionary in _ships.values():
		if e.has("motion"):
			e.shown = e.motion.p1
			e.erase("motion")
	if id >= 0:
		game.answer_request(id, 1)


func close() -> void:
	if not visible:
		return
	if not _animating.is_empty():
		_finish_animation()
	hide()
	_opened = false
	_request_id = -1
	_handover_viewer = -1
	close_handover()
	_close_menu()
	for entry in _ships.values():
		entry.sprite.queue_free()
	_ships.clear()
	_effects.clear()
	state = {}
	closed.emit()


func _open() -> void:
	_tl_round = -1 # a new battle: its own initiative cycle
	# The deaths' and blasts' art asked for now: the biggest exports of the battle.
	for key: Array in [[SFX, 3], [SFX, 4], [SFX, 5], ["sphersfx.lbx!glass=warp", 0], ["sphersfx.lbx!glass=warp", 1], [SFX + "!glass=pulsar", 52], [SFX, 6]]:
		art.sprite(String(key[0]), int(key[1]))
	_death_played.clear() # ship indexes start again in each battle
	_teleports.clear()
	_log_lines.clear()
	_fleets_key = ""
	_card_held = -1 # the console's hover area starts blank
	if _console_mode() and _card_box != null:
		_card_box.visible = false
	if _log_text != null:
		_log_text.text = ""
	_last_missiles.clear()
	_flyers_gone.clear() # item 66: a new battle remembers no stacks
	_gone.clear()
	_officer_cry.clear()
	_hp_view.clear()
	_tl_base = []
	_tl_shown = []
	show()
	move_to_front()
	_opened = true
	_last_acting = -1
	_fit_fleets()
	grab_focus()
	opened.emit()


func _my_turn() -> bool:
	return _request_id >= 0


## For drawing only: still the player's turn just after an order that leaves the ship acting
## (a weapon set ready, held or off; the missile warning cleared), until the game asks again. The
## request ends when the order is sent, so the move grid, the ring and the buttons blinked off and
## on with every weapon toggle (owner 2026-12-03).
func _turn_shown() -> bool:
	return _request_id >= 0 or Time.get_ticks_msec() < _turn_shown_until


var _turn_shown_until := 0
const QUICK_ORDERS := ["toggle_weapon", "missile_warning"]
const QUICK_ORDER_HOLD_MS := 1500


func _ships_list() -> Array:
	return state.get("ships", [])


func _ship(index: int) -> Dictionary:
	var ships := _ships_list()
	if index < 0 or index >= ships.size():
		return {}
	return ships[index]


func _alive(ship: Dictionary) -> bool:
	return not ship.is_empty() and int(ship.get("status", 1)) == 0


## Phased-out ships show (as outlines) as in the original (Draw_Ship_To_Bitmap): always in hotseat,
## else while the ship acting is the local player's; on the enemy's turn and between turns none.
func _phased_shown() -> bool:
	if bool(state.get("hotseat", false)):
		return true # every turn in hotseat, as the original
	var acting := _ship(int(state.get("ship", -1)))
	return not acting.is_empty() and _mine(acting)


## A phased-out ship not drawn at all (the enemy's turn, item 98): nothing may mark its place, no
## hover, crescent or acting ring (the original draws nothing for it then). While its phase-out's
## darkening plays it is still drawn.
func _unseen(index: int) -> bool:
	return int(_ship(index).get("special_status", 0)) == 4 and not _phased_shown() and _cloak_darkness(index).is_empty()


func _mine(ship: Dictionary) -> bool:
	return int(ship.get("owner", -1)) == int(state.get("player", -2))


func _center(ship: Dictionary) -> Vector2:
	return Vector2(float(ship.get("cx", 0)), float(ship.get("cy", 0)))


func _color(ship: Dictionary) -> Color:
	var c := int(ship.get("color", -1))
	return PLAYER_COLORS[c] if c >= 0 and c < PLAYER_COLORS.size() else MONSTER_COLOR


func _acted(index: int) -> bool:
	return index != int(state.get("ship", -1)) and not _order.has(index)


# ---- Ships ----

func _sync_ships() -> void:
	var seen := {}
	for ship: Dictionary in _ships_list():
		var index := int(ship.i)
		seen[index] = true
		if not _alive(ship):
			if _ships.has(index):
				_ships[index].sprite.queue_free()
				_ships.erase(index)
			continue
		var sprite_info: Dictionary = ship.get("sprite", {})
		var lbx := String(sprite_info.get("lbx", ""))
		var entry := int(sprite_info.get("entry", -1))
		if not _ships.has(index):
			var sprite := Sprite2D.new()
			sprite.centered = false # placed by each frame's origin in the sprite's box (_apply_texture)
			sprite.region_enabled = true # padded past the texture: room for the shield glow
			sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
			var material := ShaderMaterial.new()
			material.shader = SHIELD_SHADER
			sprite.material = material
			_ship_layer.add_child(sprite)
			_ships[index] = {"sprite": sprite, "shown": _center(ship), "angle": _facing_angle(ship), "key": ""}
		var entry_data: Dictionary = _ships[index]
		entry_data["goal"] = _center(ship)
		entry_data["goal_angle"] = _facing_angle(ship)
		entry_data["lbx"] = lbx
		entry_data["entry"] = entry
		entry_data["planet"] = bool(ship.get("planet", false))
		_apply_texture(index)
		_apply_shield(index, ship)
	for index in _ships.keys():
		if not seen.has(index):
			_ships[index].sprite.queue_free()
			_ships.erase(index)


## The colony's planet as the galaxy's rendered globe (owner, 2026-12-15: "we should use the new
## ones if we can here"), when the galaxy's look is Rendered (Options' GALAXY LOOK): a child of its
## sprite, as wide as the picture (CMBTPLNT's planets fill their frame), the picture hidden. Its
## climate is the picture's (entry = size + climate * 6); lit from the upper left, turning slowly.
## The galaxy's look (Options' GALAXY LOOK), read once and then set by the frontend when it
## changes: `_apply_globe` runs every animation tick, too often to read the settings file.
var rendered_look := bool(Themes.saved_value("galaxy", "rendered", true))


func _apply_globe(e: Dictionary, s: Dictionary, picture: Texture2D) -> void:
	var sprite: Sprite2D = e.sprite
	var globe: Node2D = e.get("globe")
	# The look can change during the battle (Options' GALAXY LOOK): the globe follows it.
	if not rendered_look:
		if globe != null:
			globe.queue_free()
			e.erase("globe")
			sprite.self_modulate.a = 1.0
		return
	if globe == null:
		var ramp := Globe.colour_ramp(picture)
		if ramp.is_empty():
			return # asked again with the next frame's texture
		globe = Globe.make("Globe", clampi(int(e.entry) / 6, 0, 9), ramp, Vector3(-0.6, -0.45, 0.65), 0.37, 0.0,
			TAU / 60.0, 0.25)
		sprite.add_child(globe)
		e["globe"] = globe
	# Sized on every call: the 1x picture stands in while HD art decodes, then the HD one (another
	# scale) replaces it, and the sprite's own scale changes with it.
	var box: Vector2 = s.size
	globe.scale = Vector2.ONE * box.x * 0.5 * float(s.scale) * Globe.EXTENT
	sprite.self_modulate.a = 0.0 # the picture stays for its size and picking, unseen


func _facing_angle(ship: Dictionary) -> float:
	if bool(ship.get("planet", false)):
		return 0.0
	return -float(int(ship.get("facing", 0))) * PI / 8.0


func _apply_texture(index: int) -> void:
	var e: Dictionary = _ships[index]
	var sprite: Sprite2D = e.sprite
	var s: Dictionary = art.sprite(e.lbx, e.entry)
	if s.is_empty():
		return
	var frames: Array = s.frames
	# Combat ships: frames 0-3 face east; 0 is the hull alone, 1-3 add the engines' flames, so only
	# 1-3 cycle (owner, 2026-11-15: the flameless frame made every ship blink once a cycle).
	var frame := 0
	if not e.planet and frames.size() >= 4:
		frame = 1 + _anim_frame % 3
	frame = clampi(frame, 0, frames.size() - 1)
	var tex: Texture2D = frames[frame]
	if sprite.texture != tex:
		sprite.texture = tex
	sprite.scale = Vector2.ONE / float(s.scale)
	# Each frame sits at its own origin in the sprite's box (frames 1-3 are wider: the flames), and
	# the box's centre is the ship's: the hull no longer jumps between frames.
	var box: Vector2 = s.size
	var origin: Vector2 = s.origins[frame]
	# Room for the full shield round the frame: the most a legacy shield grows (10 layers), so the
	# padding never changes with damage.
	var pad := 10.0 * 1.2 * float(s.scale) + 2.0 * float(s.scale)
	if e.planet:
		pad = 0.0
	sprite.region_rect = Rect2(-pad, -pad, tex.get_width() + 2.0 * pad, tex.get_height() + 2.0 * pad)
	sprite.offset = (origin - box / 2.0) * float(s.scale) - Vector2(pad, pad)
	e["pad"] = pad
	e["size"] = box
	e["art_scale"] = float(s.scale)
	if e.planet:
		_apply_globe(e, s, frames[0])
	var material := sprite.material as ShaderMaterial
	if material != null and not e.planet and frames.size() >= 4:
		var hull: Texture2D = frames[0]
		material.set_shader_parameter("hull_tex", hull)
		material.set_shader_parameter("hull_offset", (s.origins[0] - origin) * float(s.scale))
		material.set_shader_parameter("hull_size", Vector2(hull.get_width(), hull.get_height()))
		material.set_shader_parameter("use_hull", 1.0)
	_apply_shield(index, _ship(index))


func _apply_shield(index: int, ship: Dictionary) -> void:
	var e: Dictionary = _ships[index]
	var material: ShaderMaterial = e.sprite.material
	var shield: Dictionary = ship.get("shield", {})
	var layers := float(shield.get("layers", 0))
	var art_scale := float(e.get("art_scale", 1.0))
	# One legacy outline layer was one 1x pixel on a 640-pixel screen; at HD sizes it reads as more.
	var thickness := layers * 1.2 * art_scale
	var max_arc := maxf(float(shield.get("max", 0)), 1.0)
	var arcs: Array = shield.get("arcs", [0, 0, 0, 0])
	var strengths := Vector4(
		clampf(float(arcs[0]) / max_arc, 0.0, 1.0), clampf(float(arcs[1]) / max_arc, 0.0, 1.0),
		clampf(float(arcs[2]) / max_arc, 0.0, 1.0), clampf(float(arcs[3]) / max_arc, 0.0, 1.0))
	material.set_shader_parameter("arcs", strengths)
	material.set_shader_parameter("thickness_px", 0.0 if e.planet else thickness)
	var show_health := _always_health or _alt_held or index == _hover_ship
	material.set_shader_parameter("shield_on", 1.0 if show_health else 0.0)
	e.sprite.modulate = Color(1, 1, 1, 0.62) if _acted(index) and not e.planet else Color.WHITE


## Alt shows every ship's hull arcs and every stack's aim channel while held.
func _set_alt_held(held: bool) -> void:
	if held == _alt_held:
		return
	_alt_held = held
	for index in _ships.keys():
		_apply_shield(index, _ship(index))
	_marks.queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_set_alt_held(false)
	elif what == NOTIFICATION_THEME_CHANGED and _arranged != "":
		# The narrow buttons' trimmed styleboxes and Clear Field's equal widths came from the old
		# theme: arranged again from the new one.
		_arranged = ""
		_arrange_actions.call_deferred(_battle_layout)


## Play-test item 71 (owner, 2026-12-05; also on Reddit): a battle with a space amoeba stopped on
## the amoeba's turn, the music playing: the rules wait for an animation the view never finished.
## An animation unanswered for ANIMATION_LOG_S is logged with what it waits on; at ANIMATION_GIVE_UP_S
## it is finished anyway, so the battle goes on.
const ANIMATION_LOG_S := 10.0
const ANIMATION_GIVE_UP_S := 20.0
var _animation_logged := -1


func _animation_watchdog() -> void:
	if _animating.is_empty() or smoke_hold:
		return # a smoke holding an animation on purpose (its shots) is not a stall
	var id := int(_animating.get("id", -1))
	var age := (Time.get_ticks_msec() - int(_animating.get("since", Time.get_ticks_msec()))) / 1000.0
	if age < ANIMATION_LOG_S:
		return
	var why := "animation %d (%s) unanswered %.0f s: t %.2f of %.2f, waits capture %d, art hold %.1f (%s), camera hold %.1f, smoke_hold %s, visible %s, effects %d" % [
		id, _animating.get("kind", "?"), age, float(_animating.get("t", 0.0)), float(_animating.get("dur", 0.0)),
		_animating_waits_capture, _art_hold, str(_art_wait), _cam_hold, smoke_hold, visible, _effects.size()]
	if _animation_logged != id:
		_animation_logged = id
		push_warning("combat: " + why)
		print("combat: " + why)
	if age >= ANIMATION_GIVE_UP_S:
		print("combat: animation %d given up after %.0f s; the battle goes on" % [id, age])
		_animating_waits_capture = -1
		_art_hold = 0.0
		_cam_hold = 0.0
		_finish_animation()


func _process(delta: float) -> void:
	_animation_watchdog()
	if not visible:
		return
	# Alt let go where this window didn't hear it (Alt+Tab, or another window had focus): the key's
	# own state wins, or the hull arcs and channels stayed shown (owner 2026-12-03).
	if _alt_held and not Input.is_key_pressed(KEY_ALT):
		_set_alt_held(false)
	_check_hold()
	if _flyers_moving() or _aim_animating:
		_marks.queue_redraw()
		_under.queue_redraw()
	# Stacks gone from the state forget their glide.
	if not _flyers.is_empty():
		var live := {}
		for missile: Dictionary in state.get("missiles", []):
			live[int(missile.get("i", -1))] = true
		for key in _flyers.keys():
			if not live.has(key):
				# Play-test item 66 (owner, 2026-12-05): an attacking fighter stack leaves the state
				# for its attack and comes back aimed at its next target; it jumped there. Where it
				# was is kept a moment, so it glides from there when it comes back.
				var f: Dictionary = _flyers[key]
				_flyers_gone[key] = {"at": (f.from as Vector2).lerp(f.to, clampf((Time.get_ticks_msec() / 1000.0 - float(f.t)) / float(f.dur), 0.0, 1.0)),
					"when": Time.get_ticks_msec() / 1000.0, "kind": f.get("kind", "")}
				_flyers.erase(key)
	_anim_clock += delta
	if _anim_clock >= ANIM_TIME:
		_anim_clock = 0.0
		_anim_frame += 1
		for index in _ships.keys():
			_apply_texture(index)
	# Ships ease to their positions and facings: snapshots come every few legacy frames.
	for index in _ships.keys():
		var e: Dictionary = _ships[index]
		var goal: Vector2 = e.get("goal", e.shown)
		if e.has("motion"): # WP3.9d: a move segment at the legacy pace
			var m: Dictionary = e.motion
			if _cam_hold <= 0.0 and _art_hold <= 0.0:
				m.t += delta # a move starts once the camera frames it
			var k := clampf(m.t / maxf(m.dur, 0.001), 0.0, 1.0)
			e.shown = (m.p0 as Vector2).lerp(m.p1, k)
			# Owner 2026-11-22: a ship moves in a straight line facing the way it travels, and turns
			# to its final facing only once it has arrived (the next segment follows within moments).
			var travel: Vector2 = (m.p1 as Vector2) - (m.p0 as Vector2)
			if travel.length() > 0.5:
				e["travel_angle"] = travel.angle()
			e["travel_hold"] = 0.15
			if k >= 1.0:
				e.erase("motion")
		else:
			e.shown = e.shown.lerp(goal, minf(1.0, delta * 18.0))
			e["travel_hold"] = float(e.get("travel_hold", 0.0)) - delta
		var goal_angle: float = e.get("goal_angle", e.angle)
		if e.has("travel_angle") and float(e.get("travel_hold", 0.0)) > 0.0:
			goal_angle = e.travel_angle
		elif e.has("travel_angle"):
			e.erase("travel_angle")
		e.angle = lerp_angle(e.angle, goal_angle, minf(1.0, delta * 14.0))
		var spin := _spin_facing(index)
		if spin >= 0:
			e.angle = -float(spin) * PI / 8.0 # the gyro destabilizer's spin, a facing at a time
		if _teleports.has(index):
			_hold_teleport(index, e)
		e.sprite.position = e.shown + _ship_shake(index) + _ship_slide(index)
		e.sprite.rotation = e.angle
		var look := _ship_effect_look(index)
		var ship_now := _ship(index)
		var status := int(ship_now.get("special_status", 0))
		# Plasma_Darken: a cloak turning on or off (its effect), else a cloaked ship's lasting
		# darkness 6 (the noise itself is made in the shader, never repeating: plasma_time).
		var dark: Array = _cloak_darkness(index)
		if dark.is_empty() and (status == 1 or status == 5):
			dark = [6.0, 0, 1] # (the frame is unused: the shader makes the noise)
		# The player's own cloaked ships lighter than the original's darkness 6 (owner 2026-12-19: "a
		# bit too cloaked"; the enemy's stay as they are): the cloak turning on or off and the lasting
		# look scaled to OWN_CLOAK_DARKNESS, the phasing cloak's own effect left alone.
		# Not in hotseat: there the player is whoever's ship acts, so the lighter look would swap sides.
		if not dark.is_empty() and int(dark[2]) <= 2 and _mine(ship_now) and not bool(state.get("hotseat", false)):
			dark[0] = float(dark[0]) * OWN_CLOAK_DARKNESS / 6.0
		# Phased out (status 4): an outline only, as the original draws it, and only while the ship
		# acting is the player's (owner 2026-12-18: never wholly invisible; the original shows every
		# phased ship's outline then, its own and the enemy's, and nothing on the enemy's turn).
		# The phase-out's own darkening plays first (Draw_Cloak runs before the status is set, but
		# the state can bring status 4 while it plays): the outline only once it has finished.
		var outlined := status == 4 and _phased_shown() and _cloak_darkness(index).is_empty()
		if _unseen(index):
			look.a = 0.0
		e.sprite.self_modulate = look
		var globe: Node2D = e.get("globe")
		if globe != null:
			# The planet's fades and effects on the globe that shows it, and a shield hit's flash
			# (the picture's `brighten`) as a brightening.
			var flash := 1.0 + 0.6 * float(_shield_glow.get(index, 0.0))
			globe.modulate = Color(look.r * flash, look.g * flash, look.b * flash, look.a)
			e.sprite.self_modulate.a = 0.0 # its picture stays for size and picking, unseen
		var mat := e.sprite.material as ShaderMaterial
		if mat != null:
			mat.set_shader_parameter("outline_only", 1.0 if outlined else 0.0)
			mat.set_shader_parameter("art_scale", float(e.get("art_scale", 1.0))) # the outline's and darkness's pixel
			mat.set_shader_parameter("darkness", 0.0 if dark.is_empty() else float(dark[0]))
			if not dark.is_empty():
				mat.set_shader_parameter("plasma_time", float(_legacy_frame() % 100000))
				mat.set_shader_parameter("plasma_seed", 1.0 + float((index * 7919) % 97) * 0.37) # never 0: the hash mirrors round the origin
			mat.set_shader_parameter("brighten", _shield_glow.get(index, 0.0))
			var clip := _ship_clip(index)
			mat.set_shader_parameter("clip_on", 0.0 if clip.is_empty() else 1.0)
			if not clip.is_empty():
				var p_world: Vector2 = clip[0]
				var p_local: Vector2 = e.sprite.to_local(_ship_layer.to_global(p_world))
				var n_local: Vector2 = (e.sprite.to_local(_ship_layer.to_global(p_world + (clip[1] as Vector2) * 10.0)) - p_local).normalized()
				mat.set_shader_parameter("clip_plane", Vector4(p_local.x, p_local.y, n_local.x, n_local.y))
	for index in _shield_glow.keys():
		_shield_glow[index] = float(_shield_glow[index]) - delta * 8.0
		if float(_shield_glow[index]) <= 0.0:
			_shield_glow.erase(index)
	if _cam_goal != Vector2.INF and _camera_time() <= 0.0:
		_cam = _cam_goal # Instant camera (owner 2026-11-23: following the acting ship still eased)
	if _zoom_goal > 0.0 and _camera_time() <= 0.0:
		_zoom = _zoom_goal
	if _cam_goal != Vector2.INF:
		_cam = _cam.lerp(_cam_goal, minf(1.0, delta * (9.0 if _cam_hold > 0.0 else 6.0)))
		if _cam.distance_to(_cam_goal) * _zoom < 1.5:
			_cam = _cam_goal
			_cam_goal = Vector2.INF
	if _animating_waits_capture >= 0 and not art.sprite("capture", _animating_waits_capture).is_empty():
		print("capture: volley %d arrived %d ms after its event" % [_animating_waits_capture, Time.get_ticks_msec() - _capture_asked_at])
		_animating_waits_capture = -1
	if smoke_hold:
		_place_world()
		_marks.queue_redraw()
		_under.queue_redraw()
		_beams.queue_redraw()
		return
	if _zoom_goal > 0.0:
		_zoom = lerpf(_zoom, _zoom_goal, minf(1.0, delta * (9.0 if _cam_hold > 0.0 else 6.0)))
		if absf(_zoom - _zoom_goal) < 0.005:
			_zoom = _zoom_goal
			_zoom_goal = -1.0
	if _art_hold > 0.0:
		_art_hold += delta
		_art_wait = _art_wait.filter(func(key: Array) -> bool:
			return art.sprite(String(key[0]), int(key[1])).is_empty() and not art.settled(String(key[0]), int(key[1])))
		if _art_wait.is_empty() or _art_hold > ART_WAIT_MAX:
			_art_hold = 0.0
		else:
			_advance_effects(delta, true)
			_place_world()
			_layout()
			_marks.queue_redraw()
			_under.queue_redraw()
			_beams.queue_redraw()
			return # the volley starts once its art is here
	if not _frame.is_empty():
		_frame.t = float(_frame.t) + delta
		var fk := smoothstep(0.0, 1.0, clampf(float(_frame.t) / float(_frame.dur), 0.0, 1.0))
		_cam = (_frame.from_cam as Vector2).lerp(_frame.to_cam, fk)
		_zoom = lerpf(float(_frame.from_zoom), float(_frame.to_zoom), fk)
		if fk >= 1.0:
			_frame = {}
	if _cam_hold > 0.0:
		_cam_hold += delta
		var arrived := _frame.is_empty() and _cam_goal == Vector2.INF and _zoom_goal < 0.0
		if arrived or _cam_hold > FRAME_WAIT_MAX + _camera_time():
			_cam_hold = 0.0
		else:
			_advance_effects(delta, true)
			_place_world()
			_layout()
			_marks.queue_redraw()
			_under.queue_redraw()
			_beams.queue_redraw()
			return # the effect and the rules' wait start once the camera is in place
	if not _animating.is_empty() and _animating_waits_capture < 0:
		_animating.t += delta
		if _animating.t >= _animating.dur:
			_finish_animation()
	_advance_effects(delta, false)
	_place_world()
	_fill_waiting_chips()
	_ease_scrolls(delta)
	_layout()
	if _minimap != null and _minimap.visible:
		_minimap_draw.queue_redraw()
	_update_hover()
	if _toast_time > 0.0:
		_toast_time -= delta
		if _toast_time <= 0.0:
			_toast.hide()
	_marks.queue_redraw()
	_under.queue_redraw()
	_beams.queue_redraw()


## Effects' clocks. While the camera or a volley's art holds the next effect, the ones already
## playing go on (owner 2026-11-22: an explosion froze while the camera framed the next shot, and
## looked half as fast as the original's); a new one (t <= 0) waits.
func _advance_effects(delta: float, started_only: bool) -> void:
	for effect: Dictionary in _effects:
		if started_only and float(effect.t) <= 0.0:
			continue
		if effect.get("waiting", false):
			if art.sprite("capture", int(effect.entry)).is_empty():
				continue
			effect.waiting = false
		effect.t += delta
		if String(effect.kind) == "sfx":
			_effect_sounds(effect)
		if String(effect.kind) == "capture" and effect.t >= effect.life:
			art.forget("capture", int(effect.entry))
	_effects = _effects.filter(func(effect: Dictionary) -> bool: return effect.t < effect.life)


## A special's sounds play when its animation reaches them (owner 2026-11-22: the stellar
## converter's sounded while the camera was still on its way).
func _effect_sounds(effect: Dictionary) -> void:
	for part: Dictionary in effect.parts:
		if String(part.type) == "sound" and not part.get("played", false) and float(effect.t) >= float(part.get("start", 0.0)):
			part["played"] = true
			_sound(int(part.id))


# ---- Camera ----

func _place_world() -> void:
	_world.scale = Vector2(_zoom, _zoom)
	_world.position = size / 2.0 - _cam * _zoom
	_backdrop.queue_redraw()
	if _starfield != null:
		_starfield.queue_redraw()


## STARBG.LBX 0-2 (far to near) tiled across the window, sliding slower than the field as the
## camera moves (galaxy/backdrop.gd's speeds, a little faster: the battle's camera moves less).
const STAR_SPEEDS := [0.06, 0.12, 0.24]


func _draw_starfield() -> void:
	if art == null:
		return
	var legacy := maxf(size.y / 480.0, 1.0)
	var camera_screen := _cam * _zoom
	for layer in 3:
		var tex: Texture2D = art.texture("STARBG.LBX", layer)
		if tex == null:
			continue
		var tile := Vector2(640.0, 480.0) * legacy
		var offset: Vector2 = -camera_screen * float(STAR_SPEEDS[layer])
		offset = Vector2(fposmod(offset.x, tile.x), fposmod(offset.y, tile.y)) - tile
		var y: float = offset.y
		while y < size.y:
			var x: float = offset.x
			while x < size.x:
				_starfield.draw_texture_rect(tex, Rect2(Vector2(x, y), tile), false)
				x += tile.x
			y += tile.y


func _to_world(screen: Vector2) -> Vector2:
	return (screen - _world.position) / _zoom


func _to_screen(world: Vector2) -> Vector2:
	return world * _zoom + _world.position


func _on_screen(world: Vector2) -> bool:
	var at := _to_screen(world)
	return Rect2(Vector2(80, 80), (size - Vector2(160, 260)).max(Vector2.ONE)).has_point(at)


func _field_size() -> Vector2:
	var grid: Dictionary = state.get("grid", {})
	return Vector2(float(grid.get("width", 81)), float(grid.get("height", 68))) * SQUARE


## Opens on both fleets: everything alive fits, with room for the bars.
func _fit_fleets() -> void:
	var box := Rect2()
	var first := true
	for ship: Dictionary in _ships_list():
		if not _alive(ship):
			continue
		var c := _center(ship)
		if first:
			box = Rect2(c, Vector2.ZERO)
			first = false
		else:
			box = box.expand(c)
	if first:
		box = Rect2(Vector2.ZERO, _field_size())
	box = box.grow(140.0)
	var view := size - Vector2(0, 220)
	# Close enough to read the ships (the legacy screen showed 32 x 18 squares at about 2x): the
	# whole battle when it fits at that size, else the middle of it; the wheel goes wider.
	_zoom = clampf(minf(view.x / box.size.x, view.y / box.size.y), 1.2, 2.0)
	_cam = box.get_center() + Vector2(0, 50) / _zoom
	if _battle_layout != "clear":
		# The fleets in the field the side panels leave open, not under the ship's card.
		var area := _clear_area()
		_zoom = clampf(minf(area.size.x / box.size.x, area.size.y / box.size.y), 1.0, 2.0)
		_cam = box.get_center() - (area.get_center() - size / 2.0) / _zoom
	_cam_goal = Vector2.INF


func _zoom_at(screen: Vector2, factor: float) -> void:
	var before := _to_world(screen)
	_zoom = clampf(_zoom * factor, MIN_ZOOM, MAX_ZOOM)
	_place_world()
	var after := _to_world(screen)
	_cam += before - after
	_cam_goal = Vector2.INF


# ---- Drawing ----

func _draw_backdrop() -> void:
	var tex: Texture2D = art.texture("combat.lbx", 46, 0)
	var top_left := _to_world(Vector2.ZERO)
	var bottom_right := _to_world(size)
	if tex != null:
		var tile := Vector2(640, 480)
		var start := Vector2(floorf(top_left.x / tile.x) * tile.x, floorf(top_left.y / tile.y) * tile.y)
		var y := start.y
		while y < bottom_right.y:
			var x := start.x
			while x < bottom_right.x:
				_backdrop.draw_texture_rect(tex, Rect2(Vector2(x, y), tile), false)
				x += tile.x
			y += tile.y
	# The field's edge: legacy ships can't leave it.
	_backdrop.draw_rect(Rect2(Vector2.ZERO, _field_size()), Color(0.55, 0.65, 0.8, 0.18), false, 2.0 / _zoom)
	if _show_grid: # Options: the field's squares, faint
		var field := _field_size()
		var line := Color(0.55, 0.65, 0.8, 0.10)
		var x := SQUARE
		while x < field.x:
			_backdrop.draw_line(Vector2(x, 0), Vector2(x, field.y), line, 1.0 / _zoom)
			x += SQUARE
		var y := SQUARE
		while y < field.y:
			_backdrop.draw_line(Vector2(0, y), Vector2(field.x, y), line, 1.0 / _zoom)
			y += SQUARE


func _draw_marks() -> void:
	_aim_animating = false
	if state.is_empty():
		return
	var acting := int(state.get("ship", -1))
	var acting_ship := _ship(acting)
	var width := 1.0 / _zoom
	# The acting ship's legal squares lit as the original lights its grid (owner 2026-11-22), each
	# where the ship would stand (its centre), not the square's own centre: the dots drew a big
	# ship's squares half a ship off. Shown always (Options) or while the pointer is on the field.
	if _turn_shown() and _alive(acting_ship) and (_always_moves or _pointer_on_field()):
		var half := Vector2(SQUARE, SQUARE) / 2.0
		for code in state.get("legal", []):
			var square := Vector2i(int(code) / 1000, int(code) % 1000)
			var at := _square_center(square, acting_ship)
			var lit := square == _hover_square and _hover_ship < 0
			_marks.draw_rect(Rect2(at - half + Vector2(1, 1), half * 2.0 - Vector2(2, 2)), Color(AMBER, 0.30 if lit else 0.10))
			_marks.draw_rect(Rect2(at - half + Vector2(1, 1), half * 2.0 - Vector2(2, 2)), Color(AMBER, 0.55 if lit else 0.28), false, width)
	# The acting ship's ring, in the aim channel's colour while it aims at the hovered enemy.
	var aim := _aim_color(acting_ship)
	if _alive(acting_ship) and _ships.has(acting) and not _unseen(acting):
		var e: Dictionary = _ships[acting]
		var ring := Color(aim, 0.85) if aim.a > 0.0 else Color(AMBER, 0.85 if _turn_shown() else 0.45)
		_dashed_circle(e.shown, _ring_radius(acting), ring, 2.0 * width)
	# Hull crescents: the hovered ship, or every ship with "Always show health" (or Alt held).
	for index in _ships.keys():
		var ship := _ship(index)
		if not _alive(ship) or _unseen(index):
			continue
		if _always_health or _alt_held or index == _hover_ship:
			_draw_crescent(_ships[index].shown, _radius(index) + 9.0 * maxf(1.0, 1.2 / _zoom), _view_ship(ship), width)
	# One of the player's leaders aboard (the state sends no other empire's): the galaxy's leader
	# star with the level inside, on the hull's top-left corner, its screen size kept; faded as the
	# ship is.
	for index in _ships.keys():
		var ship := _ship(index)
		if not _alive(ship) or not ship.has("officer_level"):
			continue
		var alpha: float = (_ships[index].sprite as CanvasItem).self_modulate.a
		if alpha <= 0.01:
			continue
		var half := _hull_half(index) * 0.8
		_marks.draw_set_transform((_ships[index].shown as Vector2) - Vector2(half, half), 0.0, Vector2(width, width))
		LEADER_STAR.draw_star(_marks, Vector2.ZERO, 10.0, alpha, int(ship.officer_level), get_theme_default_font())
		_marks.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# Previews: a move to the hovered square, or fire at the hovered enemy (its channel is drawn
	# below, with the stacks', once their lanes are known).
	var fire := {}
	if _turn_shown() and _alive(acting_ship) and _ships.has(acting):
		var from: Vector2 = _ships[acting].shown
		var hovered := _ship(_hover_ship)
		var enemy_stack := _missile(_hover_enemy_missile())
		if _alive(hovered) and not _mine(hovered):
			fire = {"src": _ship_body(acting), "dst": _ship_body(_hover_ship), "animated": aim == FIRE_AIM,
				"partial": aim == FIRE_AIM and _some_hold_back(acting_ship, _slots_against(_hover_ship))}
		elif not enemy_stack.is_empty():
			fire = {"src": _ship_body(acting), "dst": _stack_body(enemy_stack), "animated": aim == FIRE_AIM,
				"partial": aim == FIRE_AIM and _some_hold_back(acting_ship, _slots_against_stack(_hover_enemy_missile()))}
		elif _hover_ship < 0 and _square_legal(_hover_square):
			var to := _square_center(_hover_square, acting_ship)
			_marching_dashes(from, to, Color(AMBER, 0.9), 2.5 * width, 6.0 * width, width)
			_marks.draw_circle(to, 4.0 * width * 1.5, AMBER)
			var e: Dictionary = _ships[acting]
			var tex: Texture2D = e.sprite.texture
			if tex != null:
				# The ship ends its move facing the way it travelled (legacy Move_Ship turns it to the
				# destination, Get_Facing: 16 steps, counter-clockwise from east).
				var travel := to - from
				var facing := posmod(int(round(-travel.angle() / (PI / 8.0))), 16)
				var end_angle: float = -float(facing) * PI / 8.0 if travel.length() > 1.0 else e.angle
				_marks.draw_set_transform(to, end_angle, e.sprite.scale)
				_marks.draw_texture(tex, e.sprite.offset + Vector2(e.get("pad", 0.0), e.get("pad", 0.0)), Color(1, 1, 1, 0.35))
				_marks.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# Missiles, torpedoes and fighters in flight: the original's pictures (CMBTMISL / CMBTFGTR by
	# type and facing, laid out as CMBTMIS::Draw_Missile does; fighters in their side's colours),
	# a stack without its art yet as a marker in the owner's colour.
	# Where flying stacks are going: the hovered one, or all of them while Alt is held. The player's
	# in blue, the enemy's in red.
	var stack_channels: Array = []
	for missile: Dictionary in state.get("missiles", []):
		if not _alt_held and int(missile.get("i", -1)) != _hover_missile:
			continue
		var goal := _stack_target_body(missile)
		if goal.has_area():
			stack_channels.append({"missile": missile, "src": _stack_body(missile), "dst": goal, "lane": 0.0})
	# Lanes (owner 2026-12-03): a stack's channel that would lie along the fire channel (one coming
	# for the acting ship, or passing it on the way to a ship behind) runs beside it instead: the
	# fire channel to its right, the other on the far side whichever way it runs. Only overlaps with
	# the fire channel count, never between stacks.
	var fire_lane := 0.0
	if not fire.is_empty():
		var f1: Vector2 = (fire.src as Rect2).get_center()
		var f2: Vector2 = (fire.dst as Rect2).get_center()
		for c: Dictionary in stack_channels:
			var c1: Vector2 = (c.src as Rect2).get_center()
			var c2: Vector2 = (c.dst as Rect2).get_center()
			if _channels_overlap(f1, f2, c1, c2, 26.0 * width):
				fire_lane = 13.0 * width
				c.lane = -13.0 * width if (c2 - c1).dot(f2 - f1) > 0.0 else 13.0 * width
		_draw_channel(fire.src, fire.dst, aim, fire.animated, width, _ring_radius(acting), fire.partial, fire_lane)
	# Alt and a hover: the hovered pair at full strength, every other stack's channel faint and still.
	var emphasis := _alt_held and (not fire.is_empty() or _hover_missile >= 0)
	for c: Dictionary in stack_channels:
		var missile: Dictionary = c.missile
		var faint := emphasis and int(missile.get("i", -1)) != _hover_missile
		var mine := int(missile.get("owner", -1)) == int(state.get("player", -2))
		_channel_fade = 0.35 if faint else 1.0
		_draw_channel(c.src, c.dst, MINE_AIM if mine else ENEMY_AIM, not faint, width, 0.0, false, float(c.lane))
	_channel_fade = 1.0
	var font := get_theme_default_font()
	for missile: Dictionary in state.get("missiles", []):
		var at := _flyer_at(missile)
		if _draw_flyer(missile, at):
			continue
		var owner_color := MONSTER_COLOR
		for ship: Dictionary in _ships_list():
			if int(ship.get("owner", -1)) == int(missile.get("owner", -2)):
				owner_color = _color(ship)
				break
		var heading := -float(int(missile.get("facing", 0))) * PI / 8.0
		var tip := at + Vector2(cos(heading), sin(heading)) * 7.0 * width * 1.5
		_marks.draw_line(at, tip, owner_color, 2.0 * width)
		_marks.draw_circle(at, 3.0 * width * 1.5, owner_color)
	_draw_lasting()
	_draw_effects(width)
	# The order ring.
	if _menu_ship >= 0 and _ships.has(_menu_ship):
		_draw_menu(_menu_at, width)


## Missiles, torpedoes and fighters glide between the states (owner 2026-11-23: they jumped, as if
## at 5 fps): each stack goes from where it is shown to its new place over the time since its last
## one (0.03 to 0.4 s), so it moves at the game's pace; a big jump (a new stack, or a far one) is
## taken at once. Hit tests keep the state's places.
var _flyers := {} # stack -> {from, to, t, dur, kind}
var _flyers_gone := {} # stack -> {at, when, kind}: a stack that left the state (item 66)
var flyers_back := 0 # how many came back and glided (the smoke reads it)
const FLYER_SNAP := 300.0 # world pixels: further than this, no glide
const FLYER_GONE_S := 3.0 # how long a stack that left the state is remembered
const FLYER_BACK_S := 0.4 # its glide from there when it comes back


func _flyer_at(missile: Dictionary) -> Vector2:
	var key := int(missile.get("i", -1))
	var target := Vector2(float(missile.get("x", 0)), float(missile.get("y", 0)))
	var now := Time.get_ticks_msec() / 1000.0
	var f: Dictionary = _flyers.get(key, {})
	# The same stack (owner and weapon), not a new launch that took its number.
	var kind := "%s/%s" % [missile.get("owner", -1), missile.get("type", -1)]
	if f.is_empty() and _flyers_gone.has(key):
		var gone: Dictionary = _flyers_gone[key]
		_flyers_gone.erase(key)
		var back := (gone.at as Vector2)
		if String(gone.kind) == kind and now - float(gone.when) < FLYER_GONE_S and back.distance_to(target) <= FLYER_SNAP:
			f = {"from": back, "to": target, "t": now, "dur": FLYER_BACK_S * (0.5 if _speedx2() else 1.0), "kind": kind}
			_flyers[key] = f
			flyers_back += 1
	if f.is_empty() or (f.to as Vector2).distance_to(target) > FLYER_SNAP:
		f = {"from": target, "to": target, "t": now, "dur": 0.05, "kind": kind}
		_flyers[key] = f
	elif f.to != target:
		var current: Vector2 = (f.from as Vector2).lerp(f.to, clampf((now - float(f.t)) / float(f.dur), 0.0, 1.0))
		f = {"from": current, "to": target, "t": now, "dur": clampf(now - float(f.t), 0.03, 0.4), "kind": kind}
		_flyers[key] = f
	return (f.from as Vector2).lerp(f.to, clampf((now - float(f.t)) / float(f.dur), 0.0, 1.0))


## Whether a flying stack is still gliding (the field redraws until they all arrive).
func _flyers_moving() -> bool:
	var now := Time.get_ticks_msec() / 1000.0
	for f: Dictionary in _flyers.values():
		if now - float(f.t) < float(f.dur):
			return true
	return false


## A flying stack's pictures (false while its art is on its way).
func _draw_flyer(missile: Dictionary, at: Vector2) -> bool:
	if not missile.has("lbx"):
		return false
	var name := String(missile.lbx).to_lower()
	if bool(missile.get("fighter", false)) and not bool(missile.get("monster", false)):
		var colors: Array = (state.get("side_colors", {}) as Dictionary).get(String(missile.get("side", "attacker")), [])
		if colors.size() == 16:
			var hex := PackedStringArray()
			for c in colors:
				hex.append("%06x" % int(c))
			name += "~80=" + ".".join(hex) # COMBINIT: the fighters' 0x50-0x5F take the side's colours
	var entry := int(missile.get("entry", 0))
	var s: Dictionary = art.sprite(name, entry)
	if s.is_empty():
		return false
	var frames: int = s.frames.size()
	var pictures: Array = missile.get("pictures", [])
	var fighter := bool(missile.get("fighter", false))
	for n in pictures.size():
		var p: Array = pictures[n]
		var frame := (_anim_frame + n + int(missile.get("i", 0))) % maxi(frames, 1)
		var jitter := Vector2.ZERO
		if fighter:
			# CMBTMIS::Draw_Fighter: each picture -1..+1 px off, a new offset every third frame.
			var h := hash([int(missile.get("i", 0)), n, _legacy_frame() / 3])
			jitter = Vector2(float(h % 3) - 1.0, float((h / 3) % 3) - 1.0)
		art.draw(_marks, name, entry, frame, at + Vector2(float(p[0]), float(p[1])) + jitter, 1.0)
	return true


func _radius(index: int) -> float:
	var e: Dictionary = _ships.get(index, {})
	var s: Vector2 = e.get("size", Vector2(40, 40))
	return maxf(s.x, s.y) * 0.5


## Half the hull's drawn size in world units: the frame without its flames, its empty margin and the
## shield's room (measured once per ship); the frame's half until the art arrives.
func _hull_half(index: int) -> float:
	var e: Dictionary = _ships.get(index, {})
	if e.has("hull_half"):
		return float(e.hull_half)
	var s: Dictionary = art.sprite(String(e.get("lbx", "")), int(e.get("entry", -1))) if not e.is_empty() else {}
	if s.is_empty() or (s.frames as Array).is_empty():
		return _radius(index)
	var image: Image = (s.frames[0] as Texture2D).get_image()
	if image == null:
		return _radius(index)
	var used := image.get_used_rect()
	e["hull_half"] = maxf(used.size.x, used.size.y) * 0.5 / float(s.scale)
	return float(e.hull_half)


## A ship's body for the aim channels: a square a little inside its picture.
func _ship_body(index: int) -> Rect2:
	var half := Vector2.ONE * _radius(index) * 0.8
	return Rect2((_ships[index].shown as Vector2) - half, half * 2.0)


## A flying stack's body: the box around its pictures where they are shown.
func _stack_body(missile: Dictionary) -> Rect2:
	var at := _flyer_at(missile)
	var half := 12.0
	if missile.has("lbx"):
		var s: Dictionary = art.sprite(String(missile.lbx).to_lower(), int(missile.get("entry", 0)))
		if not s.is_empty():
			half = maxf((s.size as Vector2).x, (s.size as Vector2).y) / 2.0
	var points: Array = missile.get("pictures", [])
	if points.is_empty():
		points = [[-half, -half]]
	var box := Rect2()
	for n in points.size():
		var p: Array = points[n]
		var one := Rect2(at + Vector2(float(p[0]), float(p[1])), Vector2(half, half) * 2.0)
		box = one if n == 0 else box.merge(one)
	return box


## The body a stack is heading for (a ship, or a stack it's chasing); empty when it has none.
func _stack_target_body(missile: Dictionary) -> Rect2:
	var target := int(missile.get("target", -1))
	if bool(missile.get("target_missile", false)):
		var chased := _missile(target)
		return Rect2() if chased.is_empty() else _stack_body(chased)
	if _ships.has(target) and _alive(_ship(target)):
		return _ship_body(target)
	return Rect2()


## How far from a box's centre its edge is, going along `u` (a unit vector).
func _edge_along(half: Vector2, u: Vector2) -> float:
	return minf(half.x / maxf(absf(u.x), 0.0001), half.y / maxf(absf(u.y), 0.0001))


## The acting ship's ring radius.
func _ring_radius(index: int) -> float:
	return _radius(index) + 6.0


## The aim channel's colour from the acting ship to the hovered enemy (ship or stack) on the
## player's turn: green when something can fire at it, the weapon chips' dim grey when nothing can
## (fired this turn, switched off, or out of reach). Transparent when it isn't aiming.
func _aim_color(acting_ship: Dictionary) -> Color:
	if not _turn_shown() or not _alive(acting_ship):
		return Color(0, 0, 0, 0)
	var hovered := _ship(_hover_ship)
	if _alive(hovered) and not _mine(hovered):
		return FIRE_AIM if not _slots_against(_hover_ship).is_empty() else DIM
	if _hover_enemy_missile() >= 0:
		return FIRE_AIM if not _slots_against_stack(_hover_enemy_missile()).is_empty() else DIM
	return Color(0, 0, 0, 0)


## Whether some of the acting ship's ready weapons (switched on, not used up this turn) are missing
## from `reach` (those that can hit the target): the channel then shows it (dashed rails, every
## second chevron dim).
func _some_hold_back(acting_ship: Dictionary, reach: Dictionary) -> bool:
	return reach.size() < _ready_count(acting_ship)


## How many of a ship's weapons can fire this turn: not destroyed, switched on, not used up.
func _ready_count(ship: Dictionary) -> int:
	var ready := 0
	for weapon: Dictionary in ship.get("weapons", []):
		if int(weapon.get("count", 0)) > 0 and int(weapon.get("active", 1)) == 1 and not bool(weapon.get("spent", false)):
			ready += 1
	return ready


## Whether the channel c1 -> c2 lies along the fire channel f1 -> f2 on screen: a third or more of
## the fire channel within `near` (field units) of it.
func _channels_overlap(f1: Vector2, f2: Vector2, c1: Vector2, c2: Vector2, near: float) -> bool:
	var close := 0
	for i in range(1, 20):
		var p := f1.lerp(f2, float(i) / 20.0)
		if p.distance_to(Geometry2D.get_closest_point_to_segment(p, c1, c2)) < near:
			close += 1
	return close >= 6


var _channel_fade := 1.0 # a faint channel's strength (Alt with a hover: those not hovered)


## An aim channel from `src` to `dst` (owner 2026-12-03): two rails from the source's outline
## flaring into an arrowhead at the target, chevrons running along between them (still when
## `animated` is false). The outline is the acting ship's ring when `ring` > 0 (drawn with the
## ring), else a rounded box drawn here; each rail starts exactly on it. `k` is one screen pixel in
## field units. Close together the box, the gap at the target and the head shrink and the chevrons
## give way to a pulsing head; with no room left (touching or overlapping) a solid arrowhead sits
## between the two bodies. `partial`: only some of the ready weapons will fire, shown as dashed
## rails and every second chevron dim.
## `lane`: the whole channel runs that far to the side of its line (lanes: _draw_marks).
func _draw_channel(src: Rect2, dst: Rect2, color: Color, animated: bool, k: float, ring := 0.0, partial := false, lane := 0.0) -> void:
	var a := src.get_center()
	var b := dst.get_center()
	var length := a.distance_to(b)
	if length < 1.0:
		return
	var u := (b - a) / length
	var n := Vector2(-u.y, u.x)
	var at := func(t: float, side: float) -> Vector2: return a + u * t + n * (side + lane)
	var src_edge := _edge_along(src.size / 2.0, u)
	var dst_edge := _edge_along(dst.size / 2.0, u)
	var pad := clampf((length - src_edge - dst_edge) / 4.0, 3.0 * k, 10.0 * k)
	var hw := 9.0 * k
	var half := Vector2.ZERO
	var corner := 0.0
	if ring <= 0.0:
		var box := src.grow(pad + absf(lane)) # wide enough that a lane's rails still start on it
		half = box.size / 2.0
		corner = minf(8.0 * k, pad + 3.0 * k)
		_channel_stroke(_rounded_rect(box, corner), color, 0.9, 1.6 * k)
	var start_left := _outline_exit(half, corner, ring, u, n, hw + lane)
	var start_right := _outline_exit(half, corner, ring, u, n, -hw + lane)
	var start := maxf(start_left, start_right)
	var tip := length - dst_edge - pad
	var room := tip - start
	# With no room for a running chevron, the arrowhead pulses instead (still when not animated).
	var pulse := 0.5
	if animated:
		pulse = 0.5 + 0.5 * sin(Time.get_ticks_msec() / 1000.0 * TAU * 1.2)
	if room < 18.0 * k:
		if animated:
			_aim_animating = true
		var mid := (src_edge + length - dst_edge) / 2.0
		var head := PackedVector2Array([at.call(mid + 9.0 * k, 0.0), at.call(mid - 9.0 * k, 11.0 * k),
				at.call(mid - 4.0 * k, 0.0), at.call(mid - 9.0 * k, -11.0 * k), at.call(mid + 9.0 * k, 0.0)])
		_marks.draw_colored_polygon(head.slice(0, 4), Color(color, (0.2 + 0.5 * pulse) * _channel_fade))
		_channel_stroke(head, color, 0.7 + 0.3 * pulse, 1.8 * k)
		return
	var head_len := minf(22.0 * k, room * 0.45)
	var head_half := minf(17.0 * k, hw + head_len * 0.4)
	var base := tip - head_len
	for side: float in [1.0, -1.0]:
		var from_outline := start_left if side > 0.0 else start_right
		if partial:
			var d := from_outline
			while d < base:
				_channel_stroke(PackedVector2Array([at.call(d, side * hw), at.call(minf(d + 8.0 * k, base), side * hw)]), color, 1.0, 1.8 * k)
				d += 14.0 * k
			_channel_stroke(PackedVector2Array([at.call(base, side * hw), at.call(base, side * head_half), at.call(tip, 0.0)]),
					color, 1.0, 1.8 * k)
		else:
			_channel_stroke(PackedVector2Array([at.call(from_outline, side * hw), at.call(base, side * hw),
					at.call(base, side * head_half), at.call(tip, 0.0)]), color, 1.0, 1.8 * k)
	var first := start + 6.0 * k
	var last := base - 2.0 * k
	# Close-set chevrons; for a partial channel tighter still on a short run, so a solid and a dim
	# one show together as often as possible.
	var gap := 14.0 * k
	if partial:
		gap = clampf((last - first) / 2.5, 9.0 * k, 14.0 * k)
	var c := minf(5.5 * k, gap * 0.4)
	if last - first < c * 2.0:
		if animated:
			_aim_animating = true
		_marks.draw_colored_polygon(PackedVector2Array([at.call(base, head_half), at.call(tip, 0.0),
				at.call(base, -head_half)]), Color(color, (0.1 + 0.45 * pulse) * _channel_fade))
		return
	# Chevron j sits at j * gap + shift; counting from a fixed origin keeps "every second one" on
	# the same chevrons as they run.
	var shift := gap * 0.5
	if animated:
		_aim_animating = true
		shift = fmod(Time.get_ticks_msec() / 1000.0 * 60.0 * k, gap * 2.0)
	var fade_span := minf(18.0 * k, (last - first) / 2.0)
	var j := ceili((first - shift) / gap)
	while j * gap + shift < last:
		var t := j * gap + shift
		var fade := clampf(minf(t - first, last - t) / fade_span, 0.0, 1.0)
		if fade > 0.0:
			var dim := partial and posmod(j, 2) == 1
			_channel_stroke(PackedVector2Array([at.call(t - c, -c * 1.1), at.call(t + c * 0.6, 0.0),
					at.call(t - c, c * 1.1)]), color, fade * (0.3 if dim else 1.0), (1.2 if dim else 2.2) * k)
		j += 1


## How far along `u` from the source's centre a line `side` off the centre line leaves its outline:
## a circle of radius `ring` when > 0, else a box of half size `half` with corners rounded by `corner`.
func _outline_exit(half: Vector2, corner: float, ring: float, u: Vector2, n: Vector2, side: float) -> float:
	if ring > 0.0:
		return sqrt(maxf(0.0, ring * ring - side * side))
	var inside := func(t: float) -> bool:
		var p := (u * t + n * side).abs()
		var q := p - (half - Vector2(corner, corner))
		if q.x <= 0.0 or q.y <= 0.0:
			return p.x <= half.x and p.y <= half.y
		return q.length_squared() <= corner * corner
	if not inside.call(0.0):
		return 0.0
	var lo := 0.0
	var hi := half.x + half.y + absf(side)
	for i in 20:
		var mid := (lo + hi) / 2.0
		if inside.call(mid):
			lo = mid
		else:
			hi = mid
	return lo


## A dashed line whose dashes run from `from` to `to`; `dash` is both a dash's length and the gap.
func _marching_dashes(from: Vector2, to: Vector2, color: Color, line: float, dash: float, k: float) -> void:
	var length := from.distance_to(to)
	if length < 1.0:
		return
	_aim_animating = true
	var u := (to - from) / length
	var t := fmod(Time.get_ticks_msec() / 1000.0 * 30.0 * k, dash * 2.0) - dash * 2.0
	while t < length:
		var a := maxf(t, 0.0)
		var b := minf(t + dash, length)
		if b > a:
			_marks.draw_line(from + u * a, from + u * b, color, line)
		t += dash * 2.0


## A channel line: a soft glow under a solid stroke.
func _channel_stroke(points: PackedVector2Array, color: Color, alpha: float, line: float) -> void:
	_marks.draw_polyline(points, Color(color, 0.22 * alpha * _channel_fade), line + 4.0 * line / 1.8, true)
	_marks.draw_polyline(points, Color(color, 0.95 * alpha * _channel_fade), line, true)


## A closed outline of `rect` with rounded corners.
func _rounded_rect(rect: Rect2, radius: float) -> PackedVector2Array:
	var r := minf(radius, minf(rect.size.x, rect.size.y) / 2.0)
	var points := PackedVector2Array()
	var corners := [[rect.end - Vector2(r, r), 0.0], [Vector2(rect.position.x + r, rect.end.y - r), PI / 2.0],
			[rect.position + Vector2(r, r), PI], [Vector2(rect.end.x - r, rect.position.y + r), PI * 1.5]]
	for corner: Array in corners:
		for i in 5:
			var angle: float = float(corner[1]) + PI / 2.0 * float(i) / 4.0
			points.append((corner[0] as Vector2) + Vector2(cos(angle), sin(angle)) * r)
	points.append(points[0])
	return points


func _dashed_circle(at: Vector2, radius: float, color: Color, line: float) -> void:
	var steps := 40
	for i in steps:
		if i % 2 == 1:
			continue
		var a0 := TAU * float(i) / steps
		_marks.draw_arc(at, radius, a0, a0 + TAU / steps, 4, color, line)


## The hull crescent (B4): armour on the outer arc, shrinking from both tips to the centre; inside,
## structure on the left and systems on the right, each empty at the centre.
func _draw_crescent(at: Vector2, radius: float, ship: Dictionary, width: float) -> void:
	var half := PI / 3.0
	var bottom := PI / 2.0
	var line := 3.5 * width * maxf(1.0, _zoom * 0.8)
	var gap := line * 1.9
	var armor := _fraction(ship.get("armor", {}))
	var structure := _fraction(ship.get("structure", {}))
	var systems := _fraction(ship.get("systems", {}))
	var inner := radius - gap
	var notch := 0.03
	_marks.draw_arc(at, radius, bottom - half, bottom + half, 40, TRACK_COLOR, line, true)
	_marks.draw_arc(at, inner, bottom + notch, bottom + half, 24, TRACK_COLOR, line, true)
	_marks.draw_arc(at, inner, bottom - half, bottom - notch, 24, TRACK_COLOR, line, true)
	if armor > 0.0:
		_marks.draw_arc(at, radius, bottom - half * armor, bottom + half * armor, 40, ARMOR_COLOR, line, true)
	if structure > 0.0:
		_marks.draw_arc(at, inner, bottom + notch, bottom + notch + (half - notch) * structure, 24, STRUCTURE_COLOR, line, true)
	if systems > 0.0:
		_marks.draw_arc(at, inner, bottom - notch - (half - notch) * systems, bottom - notch, 24, SYSTEMS_COLOR, line, true)


## Health as the bars show it: during a volley, the target's as each weapon lands (owner
## 2026-11-22), from the engine's per-weapon record (the beam event's "before" and shots' "after");
## else the state's.
const BARS_GROUP := &"combat_bars"
var _hp_view := {} # ship index -> {"effect": the volley, "pools": {armor, structure, systems}}


func _view_ship(ship: Dictionary) -> Dictionary:
	if ship.is_empty() or _hp_view.is_empty():
		return ship
	var index := int(ship.get("i", -1))
	var view: Dictionary = _hp_view.get(index, {})
	if view.is_empty():
		return ship
	var effect: Dictionary = view.effect
	if float(effect.t) >= float(effect.life) or not _effects.has(effect):
		_hp_view.erase(index)
		return ship
	var out := ship.duplicate()
	for key in ["armor", "structure", "systems"]:
		var pool: Dictionary = (ship.get(key, {}) as Dictionary).duplicate()
		pool["now"] = int((view.pools as Dictionary).get(key, pool.get("now", 0)))
		out[key] = pool
	return out


func _set_hp_view(index: int, effect: Dictionary, pools: Dictionary) -> void:
	if pools.is_empty():
		return
	_hp_view[index] = {"effect": effect, "pools": pools}
	get_tree().call_group(BARS_GROUP, "queue_redraw")


func _fraction(pool: Dictionary) -> float:
	var top := float(pool.get("max", 0))
	if top <= 0.0:
		return 0.0
	return clampf(float(pool.get("now", 0)) / top, 0.0, 1.0)


# ---- The order ring ----

func _menu_reason(item: String) -> String:
	return _order_reason(item, _ship(_menu_ship))


## Why `ship` can't take an order now, or "" (the ring's and the buttons' rules).
func _order_reason(item: String, ship: Dictionary) -> String:
	match item:
		"wait":
			return "" if bool(state.get("can_wait", true)) else "Not in this wait stage"
		"retreat":
			if bool(ship.get("retreating", false)):
				return "Already retreating"
			if bool(ship.get("planet", false)):
				return "A planet can't retreat"
			if int(ship.get("speed", 0)) < 1:
				return "No speed to retreat"
			return ""
		"board":
			return "No marines aboard" if int(ship.get("marines", 0)) <= 0 else ""
		"scan":
			# A rule without scanning (combat disable_scan): the slot stays, greyed (the ring
			# keeps its layout); the original screen has no Scan button then.
			return "" if bool(state.get("can_scan", true)) else "Scanning is off in these rules"
		"self_destruct":
			return "A planet can't self-destruct" if bool(ship.get("planet", false)) else ""
	return ""


func _draw_menu(at: Vector2, width: float) -> void:
	var inner := MENU_INNER / _zoom
	var outer := inner + 62.0 / _zoom
	var font := get_theme_default_font()
	for i in MENU_ITEMS.size():
		var item: String = MENU_ITEMS[i]
		var a0 := -PI / 2.0 - PI / 6.0 + i * PI / 3.0 + 0.04
		var a1 := a0 + PI / 3.0 - 0.08
		var refused := _menu_reason(item) != ""
		var fill := Color(0.06, 0.09, 0.15, 0.92)
		if item == "self_destruct":
			fill = Color(0.24, 0.08, 0.08, 0.92)
		if i == _menu_hover and not refused:
			fill = Color(AMBER, 0.32)
		var points := PackedVector2Array()
		var steps := 12
		for s in steps + 1:
			var a := lerpf(a0, a1, float(s) / steps)
			points.append(at + Vector2(cos(a), sin(a)) * outer)
		for s in steps + 1:
			var a := lerpf(a1, a0, float(s) / steps)
			points.append(at + Vector2(cos(a), sin(a)) * inner)
		_marks.draw_colored_polygon(points, Color(fill, fill.a * (0.55 if refused else 1.0)))
		points.append(points[0])
		_marks.draw_polyline(points, Color(0.29, 0.35, 0.45), width)
		var mid := (a0 + a1) / 2.0
		var label: String = MENU_LABELS[item]
		if item == "self_destruct" and _menu_confirm == "self_destruct":
			label = "SURE?"
		var color := Color(0.85, 0.88, 0.93)
		if refused:
			color = Color(0.42, 0.48, 0.56)
		elif item == "self_destruct":
			color = Color(1.0, 0.55, 0.48)
		var lines := label.split("\n")
		var font_size := 13
		var center := at + Vector2(cos(mid), sin(mid)) * (inner + outer) / 2.0
		_marks.draw_set_transform(center, 0.0, Vector2.ONE / _zoom)
		for l in lines.size():
			var text_size := font.get_string_size(lines[l], HORIZONTAL_ALIGNMENT_CENTER, -1, font_size)
			var y := (float(l) - (lines.size() - 1) / 2.0) * (font_size + 2) + font_size * 0.35
			_marks.draw_string(font, Vector2(-text_size.x / 2.0, y), lines[l], HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)
		_marks.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	if _menu_hover >= 0:
		var reason := _menu_reason(MENU_ITEMS[_menu_hover])
		if reason == "" and MENU_ITEMS[_menu_hover] == "retreat":
			reason = "Leaves at the start of your next turn"
		if reason != "":
			_show_toast(reason, 0.2)


func _menu_index_at(screen: Vector2) -> int:
	if _menu_ship < 0 or not _ships.has(_menu_ship):
		return -1
	var at := _menu_at
	var w := _to_world(screen)
	var d := w.distance_to(at)
	var inner := MENU_INNER / _zoom
	var outer := inner + 62.0 / _zoom
	if d < inner or d > outer:
		return -1
	var a := fposmod((w - at).angle() + PI / 2.0 + PI / 6.0, TAU)
	return clampi(int(a / (PI / 3.0)), 0, MENU_ITEMS.size() - 1)


## The order ring for the acting ship, centred on `at` (world; the ship itself when not given).
func _open_menu(index: int, at := Vector2.INF) -> void:
	_menu_ship = index
	_menu_at = at if at != Vector2.INF else (_ships[index].shown if _ships.has(index) else _center(_ship(index)))
	_menu_hover = -1
	_menu_confirm = ""


## The right button held still on the field (owner 2026-11-24: one way to summon the ring, a long
## right click anywhere): the ring opens at the pointer for the acting ship.
func _check_hold() -> void:
	if _hold_from == Vector2.INF or _hold_opened:
		return
	if _dragged or not Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		_hold_from = Vector2.INF # panned, or the release went elsewhere
		return
	if Time.get_ticks_msec() - _hold_ms < HOLD_MS:
		return
	_hold_from_open(_hold_from)


func _hold_from_open(screen: Vector2) -> void:
	var acting := int(state.get("ship", -1))
	var ship := _ship(acting)
	if not _my_turn() or not _alive(ship) or not _mine(ship):
		_hold_from = Vector2.INF
		return
	_hold_opened = true
	_open_menu(acting, _to_world(screen))
	_marks.queue_redraw()
	_under.queue_redraw()


func _close_menu() -> void:
	_hold_opened = false
	_hold_from = Vector2.INF
	_menu_ship = -1
	_menu_hover = -1
	_menu_confirm = ""


func _menu_pick(i: int) -> void:
	var item: String = MENU_ITEMS[i]
	var reason := _menu_reason(item)
	if reason != "":
		_show_toast(reason)
		return
	if item == "scan":
		_close_menu()
		_arm_scan()
		return
	if item == "board": # as the legacy BOARD button: then the target ship
		_close_menu()
		_board_mode = true
		_show_toast("Click the enemy ship to board")
		return
	if item == "self_destruct" and _menu_confirm != "self_destruct":
		_menu_confirm = "self_destruct" # a second click confirms
		return
	_close_menu()
	_act({"action": item})


## The order buttons (the ring's orders for the acting ship).
func _order_list() -> Array:
	var list := []
	for item: String in ORDERS:
		if _order_buttons.has(item):
			list.append(_order_buttons[item])
	return list


func _order_pressed(item: String) -> void:
	var reason := _order_reason(item, _ship(int(state.get("ship", -1))))
	if reason != "":
		_show_toast(reason)
		return
	match item:
		"scan":
			_arm_scan()
		"board":
			_board_mode = true
			_show_toast("Click the enemy ship to board")
		"self_destruct":
			var b: Button = _order_buttons.self_destruct
			if not _destruct_armed:
				_destruct_armed = true # a second click confirms, as on the ring
				b.text = "Confirm?"
				_show_toast("Click Self-Destruct again to destroy the ship")
				return
			_destruct_armed = false
			b.text = _destruct_text()
			_act({"action": "self_destruct"})
		_:
			_act({"action": item})


# ---- Hover and squares ----

func _update_hover() -> void:
	var mouse := get_local_mouse_position()
	var world := _to_world(mouse)
	var best := -1
	var best_d := INF
	for index in _ships.keys():
		var e: Dictionary = _ships[index]
		var d: float = world.distance_to(e.shown)
		if d < _radius(index) * 0.85 and d < best_d and not _unseen(index):
			best = index
			best_d = d
	var stack := -1
	if _chip_hover >= 0 and _ships.has(_chip_hover) and not _unseen(_chip_hover):
		best = _chip_hover # its initiative chip is under the pointer
	else:
		stack = _missile_at(world)
		if stack >= 0:
			best = -1 # a stack's picture wins over a ship it overlaps
	if _menu_ship >= 0:
		_menu_hover = _menu_index_at(mouse)
	if best != _hover_ship:
		_hover_ship = best
		for index in _ships.keys():
			_apply_shield(index, _ship(index))
	_hover_missile = stack
	_hover_square = _square_at(world)
	_place_card()
	_update_warning()


## The missile warning toast. 1: the game's warning is up (a move stopped short of missiles); Clear
## dismisses it as a click on the legacy lamp did (to 2: the next move goes ahead; owner 2026-11-22:
## one button). 2: a hint (owner 2026-11-23): the square under the pointer is a move that runs into
## a torpedo, which the original's warning skips (the battle state's torpedo_squares); the move
## still goes ahead, so no button.
func _update_warning() -> void:
	var my_turn := _turn_shown()
	var warning := 0
	if my_turn and int(state.get("missile_warning", 0)) == 1:
		warning = 1
	elif my_turn and _hover_square.x >= 0 and _torpedo_squares.has(_hover_square.x * 1000 + _hover_square.y):
		warning = 2
	if warning != _last_missile_warning:
		if warning > 0:
			_warn_label.text = "MISSILE WARNING: IMPACT IMMINENT" if warning == 1 else "TORPEDO WARNING: THIS MOVE RUNS INTO A TORPEDO"
			_missile_button.visible = warning == 1
			_warn_panel.reset_size()
		var tween := create_tween()
		if warning > 0 and _last_missile_warning == 0:
			_warn_panel.show()
			tween.tween_property(self, "_warn_anim", 1.0, 0.22).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		elif warning == 0:
			tween.tween_property(self, "_warn_anim", 0.0, 0.18).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
			tween.tween_callback(func():
				if _last_missile_warning == 0: # not shown again meanwhile (the pointer back on a square)
					_warn_panel.hide())
	_last_missile_warning = warning


## An enemy missile, torpedo or fighter stack whose pictures are under `world` (owner 2026-11-22:
## they could only be shot under Auto), else -1.
func _missile_at(world: Vector2) -> int:
	var best := -1
	var best_d := INF
	for missile: Dictionary in state.get("missiles", []):
		var at := Vector2(float(missile.get("x", 0)), float(missile.get("y", 0)))
		var half := 12.0
		if missile.has("lbx"):
			var s: Dictionary = art.sprite(String(missile.lbx).to_lower(), int(missile.get("entry", 0)))
			if not s.is_empty():
				half = maxf((s.size as Vector2).x, (s.size as Vector2).y) / 2.0
		var points: Array = missile.get("pictures", [])
		if points.is_empty():
			points = [[-half, -half]]
		for p: Array in points:
			var centre := at + Vector2(float(p[0]), float(p[1])) + Vector2(half, half)
			var d := world.distance_to(centre)
			if d < maxf(half, 10.0) and d < best_d:
				best = int(missile.get("i", -1))
				best_d = d
	return best


## A missile or fighter stack's state ({} once it's gone).
func _missile(stack: int) -> Dictionary:
	for missile: Dictionary in state.get("missiles", []):
		if int(missile.get("i", -1)) == stack:
			return missile
	return {}


## The hovered stack when it's the enemy's (one to fire at), else -1.
func _hover_enemy_missile() -> int:
	var stack := _missile(_hover_missile)
	if stack.is_empty() or int(stack.get("owner", -1)) == int(state.get("player", -2)):
		return -1
	return _hover_missile


## The square the acting ship would move to so that its centre lands nearest `world`.
func _square_at(world: Vector2) -> Vector2i:
	var acting := _ship(int(state.get("ship", -1)))
	if not _alive(acting):
		return Vector2i(-1, -1)
	var offset := _center(acting) - Vector2(float(acting.x), float(acting.y)) * SQUARE
	var sq := ((world - offset) / SQUARE).round()
	return Vector2i(int(sq.x), int(sq.y))


## The pointer is over the battlefield, not over a panel of the HUD.
func _pointer_on_field() -> bool:
	return get_viewport().gui_get_hovered_control() == self


func _square_center(square: Vector2i, ship: Dictionary) -> Vector2:
	var offset := _center(ship) - Vector2(float(ship.x), float(ship.y)) * SQUARE
	return Vector2(square) * SQUARE + offset


func _square_legal(square: Vector2i) -> bool:
	if square.x < 0:
		return false
	return _legal.has(square.x * 1000 + square.y)


# ---- Input ----

func _gui_input(event: InputEvent) -> void:
	# Events that bubbled up from the HUD (a scan list scrolled to its end, a label in a panel) are
	# the HUD's: they never zoom or act on the field (owner 2026-11-22).
	if (event is InputEventMouseButton) and not _pointer_on_field():
		accept_event()
		return
	var wheel := event as InputEventMouseButton
	if wheel and wheel.pressed and (wheel.button_index == MOUSE_BUTTON_WHEEL_UP or wheel.button_index == MOUSE_BUTTON_WHEEL_DOWN):
		_zoom_at(wheel.position, WHEEL_NOTCH_ZOOM if wheel.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / WHEEL_NOTCH_ZOOM)
		accept_event()
		return
	# A trackpad's two-finger scroll arrives as a pan gesture and its pinch as a magnify gesture;
	# this view took only the wheel, so on a MacBook the battle could not be zoomed at all (owner,
	# 2026-11-26). Same anchor as the wheel (the pointer): the world point under it stays under it.
	# A gesture whose pointer is over the HUD is the HUD's - its lists and bars scroll with it, as
	# Godot's own ScrollContainer does - so it is left alone, not swallowed.
	var pan := event as InputEventPanGesture
	if pan != null:
		if _pointer_on_field():
			var notches := clampf(-pan.delta.y / PAN_NOTCH_DELTA, -1.0, 1.0)
			if not is_zero_approx(notches):
				_zoom_at(pan.position, pow(WHEEL_NOTCH_ZOOM, notches))
			accept_event()
		return
	var magnify := event as InputEventMagnifyGesture
	if magnify != null:
		if _pointer_on_field():
			_zoom_at(magnify.position, magnify.factor) # the pinch asks for a ratio, not a step
			accept_event()
		return
	var motion := event as InputEventMouseMotion
	if motion:
		if _drag_from != Vector2.INF and not _hold_opened and (motion.button_mask & (MOUSE_BUTTON_MASK_LEFT | MOUSE_BUTTON_MASK_RIGHT | MOUSE_BUTTON_MASK_MIDDLE)) != 0:
			if _dragged or motion.position.distance_to(_drag_from) > 6.0:
				_dragged = true
				_cam -= motion.relative / _zoom
				_cam_goal = Vector2.INF
		accept_event()
		return
	var button := event as InputEventMouseButton
	if button == null:
		return
	accept_event()
	if button.pressed:
		_drag_from = button.position
		_dragged = false
		if button.button_index == MOUSE_BUTTON_RIGHT:
			_hold_from = button.position
			_hold_ms = Time.get_ticks_msec()
			_hold_opened = false
		return
	var was_drag := _dragged
	_drag_from = Vector2.INF
	_dragged = false
	if button.button_index == MOUSE_BUTTON_RIGHT:
		_hold_from = Vector2.INF
		if _hold_opened:
			# Released over an order: that order; in the hole or outside: the ring stays for a click.
			_hold_opened = false
			var i := _menu_index_at(button.position)
			if i >= 0:
				_menu_pick(i)
			return
	if was_drag:
		return
	if button.button_index == MOUSE_BUTTON_LEFT:
		_left_click(button.position)
	elif button.button_index == MOUSE_BUTTON_RIGHT:
		_right_click(button.position)


func _left_click(at: Vector2) -> void:
	if _menu_ship >= 0:
		var i := _menu_index_at(at)
		if i >= 0:
			_menu_pick(i)
		else:
			_close_menu()
		return
	if _board_mode:
		_board_mode = false
		var target := _ship(_hover_ship)
		if _alive(target) and not _mine(target):
			_board_target = _hover_ship
			_act({"action": "board_check", "target": _hover_ship}) # the game's checks; "board:ok" opens the popup
		else:
			_show_toast("Boarding cancelled")
		return
	if _scan_mode:
		_scan_mode = false
		if _alive(_ship(_hover_ship)):
			_show_scan(_hover_ship)
		else:
			_show_toast("Scan cancelled")
		return
	if not _my_turn():
		return
	if _hover_enemy_missile() >= 0 and not _alive(_ship(_hover_ship)):
		_act({"action": "fire_missile", "target": _hover_enemy_missile()})
		return
	var hovered := _ship(_hover_ship)
	if _alive(hovered):
		if not _mine(hovered):
			_act({"action": "fire", "target": _hover_ship})
		elif int(state.get("initiative", 1)) == 0 and _hover_ship != int(state.get("ship", -1)):
			_act({"action": "select", "target": _hover_ship})
		return
	if _square_legal(_hover_square):
		_act({"action": "move", "x": _hover_square.x, "y": _hover_square.y})


func _right_click(at: Vector2) -> void:
	if _menu_ship >= 0:
		_close_menu()
		return
	if not _my_turn():
		return
	if _hover_ship < 0: # a quick click turns the ship; held, the ring opens (_check_hold)
		var w := _to_world(at)
		_act({"action": "turn", "x": int(floorf(w.x / SQUARE)), "y": int(floorf(w.y / SQUARE))})


func _input(event: InputEvent) -> void:
	if not visible:
		return
	# A click outside the Options flyout or the scan closes it; on the field it does nothing else.
	var press := event as InputEventMouseButton
	if press != null and press.pressed and press.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		var closed := false
		if _options_panel != null and _options_panel.visible and not _options_panel.get_global_rect().has_point(press.global_position) \
				and not _option_picks.any(func(o: OptionButton) -> bool: return o.get_popup().visible) \
				and not _options_tab.get_global_rect().has_point(press.global_position):
			_close_options()
			closed = true
		if _scan_panel != null and _scan_panel.visible and not _scan_panel.get_global_rect().has_point(press.global_position):
			_hide_scan()
			closed = true
		if closed and _pointer_on_field():
			get_viewport().set_input_as_handled()
		return
	var key := event as InputEventKey
	if key == null:
		return
	if key.keycode == KEY_ALT:
		_set_alt_held(key.pressed)
		return
	if not key.pressed or key.echo:
		return
	if dialog_open.is_valid() and dialog_open.call():
		return # a dialog over the battle has the keys
	var handled := true
	match key.keycode:
		KEY_ESCAPE:
			_close_menu()
			if _options_panel != null and _options_panel.visible:
				_close_options()
			_scan_mode = false
			_hide_scan()
		KEY_S:
			if _scan_mode:
				_scan_mode = false
				_show_toast("Scan cancelled")
			else:
				_arm_scan()
		KEY_W:
			_act({"action": "wait"})
		KEY_H:
			_act({"action": "side_wait"})
		KEY_D:
			_act({"action": "done"})
		KEY_T:
			_act({"action": "end_turn"})
		KEY_A:
			_toggle_auto()
		KEY_R:
			_act({"action": "retreat"})
		KEY_SPACE, KEY_C:
			var ship := _ship(int(state.get("ship", -1)))
			if _alive(ship):
				_cam_goal = _center(ship)
		_:
			handled = false
	# Every key stays with the battle: none may reach the hidden legacy screen.
	get_viewport().set_input_as_handled()


## Auto: on the player's turn an action; while the AI plays their ships, a request the AI takes at
## its next look at the Auto button (combat::Request_Auto_Off; owner 2026-11-22: Auto couldn't
## be turned off).
var _auto_pending_on := false # Auto asked for while the enemy moved: sent on the player's next turn
var _auto_override := -1 # the state the button shows until the game's flag agrees (owner 2026-11-22: show it at once)
var _x2_pick: OptionButton
var _option_picks: Array = [] # the Options flyout's drop-downs (a pick in their lists is inside it)
var _x2_override := -1 # the speed asked for, until a state shows it


func _set_speed_x2(on: bool) -> void:
	_x2_override = 1 if on else 0
	if game != null and game.has_method("request_speed_x2"):
		game.request_speed_x2(on)


## The game's x2 speed (the original's button; legacy effect loops step two frames).
func _speedx2() -> bool:
	if _x2_override >= 0:
		return _x2_override == 1
	return bool(state.get("speedx2", false))


## The player's own Auto flag (the state's "auto" is the side moving now's: 0 on the enemy's turn).
func _auto_mine() -> bool:
	return int(state.get("auto_mine", state.get("auto", 0))) != 0


func _auto_shown() -> bool:
	if _auto_override >= 0:
		return _auto_override == 1
	return _auto_mine() or _auto_pending_on


func _toggle_auto() -> void:
	var on := _auto_mine()
	var want := not _auto_shown()
	if _my_turn():
		_auto_pending_on = false
		if want != on:
			_act({"action": "auto"})
	elif not want and on and game != null:
		_auto_pending_on = false
		game.request_auto_off()
		_show_toast("Auto off: you take over from your next ship")
	else:
		_auto_pending_on = want and not on
		_show_toast("Auto on from your next ship" if _auto_pending_on else "Auto cancelled")
	# The button shows the state asked for at once (owner 2026-11-22), until the game's flag agrees.
	_auto_override = 1 if want else 0
	_auto_button.set_pressed_no_signal(want)
	Themes.glow(_auto_button)


func _act(action: Dictionary) -> void:
	if not _my_turn():
		return
	var id := _request_id
	_request_id = -1
	_turn_shown_until = Time.get_ticks_msec() + QUICK_ORDER_HOLD_MS if QUICK_ORDERS.has(String(action.get("action", ""))) else 0
	_close_menu()
	game.answer_request_text(id, 1, JSON.stringify(action))
	_refresh_hud()


# ---- HUD (owner 2026-11-21: the active theme, not B4's fixed glass; initiative centred at the
# top, the acting ship and its weapons centred at the bottom with Wait / Done / End turn in a row
# above them). Panels are the theme's Pane, chips its Row (RowOpen when lit), buttons its own,
# labels Name / Dim / Section. Colours that mean something (fire, damage, sides) stay. ----

const ARC_NAMES := {1: "front", 2: "front wide", 3: "front wide", 4: "rear wide", 8: "rear", 12: "rear wide", 15: "all round", 16: "all round"}
const DIM := Color(0.58, 0.64, 0.72) # a label role: drawn as the theme's Dim
const TEXT := Color(0.85, 0.88, 0.93) # a label role: the theme's plain label


## A small flat box (the run bracket in the timeline): drawn over the theme's panels.
func _box(bg: Color, edge: Color, radius := 6, pad := 10.0, width := 1) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = bg
	box.border_color = edge
	box.set_border_width_all(width)
	box.set_corner_radius_all(radius)
	box.content_margin_left = pad
	box.content_margin_right = pad
	box.content_margin_top = pad * 0.7
	box.content_margin_bottom = pad * 0.7
	return box


func _panel(variation := &"Pane") -> PanelContainer:
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	p.theme_type_variation = variation
	return p


## A label in a theme role: DIM -> Dim, AMBER -> Name, TEXT -> the plain label; any other colour is
## kept (it means something: fire, damage). `font_size` 0 keeps the theme's.
func _label(text: String, font_size := 0, color := TEXT) -> Label:
	var l := Label.new()
	l.text = text
	if color == DIM:
		l.theme_type_variation = &"Dim"
	elif color == AMBER:
		l.theme_type_variation = &"Name"
	elif color != TEXT:
		l.add_theme_color_override("font_color", color)
	if font_size > 0:
		l.add_theme_font_size_override("font_size", font_size)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


## The theme's button, its key after the name; `primary` (End turn) is armed in the theme's way.
func _flat_button(text: String, key: String, pressed: Callable, primary := false) -> Button:
	var b := Button.new()
	b.text = text # the key goes in the tooltip (owner, 2026-11-22: "Just Wait is fine")
	if key != "":
		b.tooltip_text = "Key: " + key
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(pressed)
	return b


## The HUD docked to the screen's edges as the galaxy's bars are (owner, 2026-11-22): the
## initiative bar a pocket on the top edge (scrolls), Show Health and the move speed in a pocket
## under it; the acting ship and its weapons a pocket on the bottom edge with Wait / Done /
## End turn / Auto in a pocket docked on it; the round box in the bottom corner on the player's
## side (attacking: right; defending: left). _layout places them every frame.
func _build_hud() -> void:
	# The round box: a pocket on the bottom edge in the player's corner (owner 2026-11-22: framed and
	# attached to the outer frame as the other bars are).
	_top_left = _panel(&"BottomPocket")
	add_child(_top_left)
	# Kept clear of the screen frame's side bar, which crosses the box's outer side (owner
	# 2026-11-23: defending, bottom left, the text started under the frame).
	_round_margin = MarginContainer.new()
	_top_left.add_child(_round_margin)
	var tl := VBoxContainer.new()
	tl.add_theme_constant_override("separation", 2)
	tl.custom_minimum_size = Vector2(230, 0)
	_round_margin.add_child(tl)
	_round_label = _label("", 0, AMBER)
	tl.add_child(_round_label)
	_round_number = _label("", 0)
	tl.add_child(_round_number)
	_turn_label = _label("", 0)
	tl.add_child(_turn_label)
	_strength_label = _label("", 12, DIM)
	tl.add_child(_strength_label)
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 0)
	bar.custom_minimum_size = Vector2(0, 5)
	tl.add_child(bar)
	_strength_mine = ColorRect.new()
	_strength_mine.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(_strength_mine)
	_strength_theirs = ColorRect.new()
	_strength_theirs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(_strength_theirs)

	# Under the initiative bar: the Options button in its own framed tab (added first, so the bar's
	# pocket draws over the tab's top and the tab reads as hanging from it).
	_options_tab = _panel(&"Pocket")
	add_child(_options_tab)
	_top_right = _options_tab
	var options_button := _flat_button("Options", "", func():
		if _options_panel.visible:
			_close_options()
		else:
			_open_options())
	options_button.tooltip_text = "Battle options: health, grid, move squares, ship speed, layout"
	_options_tab.add_child(options_button)

	# Initiative: the top edge, half the screen wide, centred; its arrows and the wheel scroll it
	# smoothly (owner 2026-11-22: no drag).
	_timeline = _panel(&"Pocket")
	add_child(_timeline)
	var trow := HBoxContainer.new()
	trow.add_theme_constant_override("separation", 4)
	_timeline.add_child(trow)
	trow.add_child(_arrow(true, "Earlier in the order", func(): _scroll_by(_tl_scroll, -240)))
	_tl_scroll = ScrollContainer.new()
	_tl_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_tl_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_tl_scroll.gui_input.connect(func(event: InputEvent): _timeline_input(event, -1))
	trow.add_child(_tl_scroll)
	# A margin inside the scroller: the run's gold bracket was cut at its top.
	var tl_margin := MarginContainer.new()
	for side in ["margin_top", "margin_bottom", "margin_left", "margin_right"]:
		tl_margin.add_theme_constant_override(side, 3)
	_tl_scroll.add_child(tl_margin)
	_timeline_row = HBoxContainer.new()
	_timeline_row.add_theme_constant_override("separation", 6)
	tl_margin.add_child(_timeline_row)
	trow.add_child(_arrow(false, "Later in the order", func(): _scroll_by(_tl_scroll, 240)))

	_build_options()
	move_child(_options_panel, _options_tab.get_index()) # slides out from under the tab and the bar

	# The bottom: Wait / Done / End turn / Auto in their own framed tab, stepping up from the
	# weapons pocket (added first: the pocket draws over the tab's lower edge).
	# The original's missile warning lamp (owner 2026-11-22: ships stopped short of missiles with
	# nothing on screen to say why) as a toast with a button that slides up from behind the action
	# buttons; the button cycles the warning as the lamp did (on -> ignored: the next move flies
	# through -> off).
	_warn_panel = _panel(&"Pane")
	_warn_panel.hide()
	add_child(_warn_panel) # before the buttons' tab: it slides out from behind it
	var warn_col := VBoxContainer.new()
	warn_col.add_theme_constant_override("separation", 8)
	warn_col.alignment = BoxContainer.ALIGNMENT_CENTER
	_warn_panel.add_child(warn_col)
	_warn_label = _label("MISSILE WARNING: IMPACT IMMINENT", 15, FIRE)
	_warn_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	warn_col.add_child(_warn_label)
	_missile_button = _flat_button("Clear", "", func(): _act({"action": "missile_warning"}))
	_missile_button.custom_minimum_size = Vector2(96, 0)
	_missile_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	warn_col.add_child(_missile_button)
	_bottom = _panel(&"BottomPocket")
	add_child(_bottom)
	var actions_pad := MarginContainer.new() # a little taller: the buttons' lower edge showed cut
	actions_pad.add_theme_constant_override("margin_top", 2)
	actions_pad.add_theme_constant_override("margin_bottom", 6)
	_bottom.add_child(actions_pad)
	_actions_rows = VBoxContainer.new()
	_actions_rows.add_theme_constant_override("separation", 6)
	actions_pad.add_child(_actions_rows)
	_actions = HBoxContainer.new()
	_actions.add_theme_constant_override("separation", 6)
	_actions_rows.add_child(_actions)
	_orders_row = HBoxContainer.new()
	_orders_row.add_theme_constant_override("separation", 6)
	_actions_rows.add_child(_orders_row)
	# Auto, Wait, Done, End turn (owner 2026-11-24), in every layout.
	_auto_button = _flat_button("Auto", "A", _toggle_auto)
	_auto_button.tooltip_text = "The computer fights the rest of this battle for you (key: A)"
	_auto_button.theme_type_variation = &"Toggle"
	_auto_button.toggle_mode = true
	_auto_button.button_pressed = false
	_actions.add_child(_auto_button)
	_wait_button = _flat_button("Wait", "W", func(): _act({"action": "wait"}))
	_actions.add_child(_wait_button)
	_done_button = _flat_button("Done", "D", func(): _act({"action": "done"}))
	_actions.add_child(_done_button)
	_end_button = _flat_button("End turn", "T", func(): _act({"action": "end_turn"}), true)
	_actions.add_child(_end_button)
	for item: String in ORDERS:
		var order := _flat_button(String(ORDER_TEXT[item]), "", _order_pressed.bind(item))
		order.tooltip_text = String(ORDER_TIPS[item])
		_orders_row.add_child(order)
		_order_buttons[item] = order
	for b: Button in [_wait_button, _done_button, _end_button, _auto_button] + _order_list():
		b.custom_minimum_size = Vector2(96, 0)

	# The weapons pocket on the bottom edge; its weapons scroll when they don't fit (_layout).
	_strip = _panel(&"BottomPocket")
	add_child(_strip)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	_strip.add_child(row)
	_strip_row = row
	var pad_left := Control.new()
	pad_left.custom_minimum_size = Vector2(6, 0)
	row.add_child(pad_left)
	var who := VBoxContainer.new()
	who.add_theme_constant_override("separation", 2)
	who.custom_minimum_size = Vector2(130, 0)
	row.add_child(who)
	_strip_name = _label("", 14, AMBER)
	who.add_child(_strip_name)
	_strip_info = _label("", 11, DIM)
	who.add_child(_strip_info)
	_strip_bars = _bars_control(Vector2(130, 8))
	who.add_child(_strip_bars)
	row.add_child(VSeparator.new())
	_wp_left = _arrow(true, "More weapons", func(): _scroll_by(_wp_scroll, -200))
	row.add_child(_wp_left)
	_wp_scroll = ScrollContainer.new()
	_wp_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_wp_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_wp_scroll.gui_input.connect(func(event: InputEvent): _weapons_input(event, -1))
	row.add_child(_wp_scroll)
	_strip_weapons = HBoxContainer.new()
	_strip_weapons.add_theme_constant_override("separation", 4)
	_wp_scroll.add_child(_strip_weapons)
	_wp_right = _arrow(false, "More weapons", func(): _scroll_by(_wp_scroll, 200))
	row.add_child(_wp_right)
	var pad_right := Control.new()
	pad_right.custom_minimum_size = Vector2(6, 0)
	row.add_child(pad_right)

	_card = _panel()
	_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_card.hide()
	add_child(_card)
	var cv := VBoxContainer.new()
	cv.add_theme_constant_override("separation", 5)
	cv.custom_minimum_size = Vector2(230, 0)
	_card.add_child(cv)
	_card_box = cv
	_card_title = _label("", 14, AMBER)
	cv.add_child(_card_title)
	_card_bars = _bars_control(Vector2(230, 8))
	cv.add_child(_card_bars)
	_card_body = _label("", 12)
	_card_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_card_body.custom_minimum_size = Vector2(230, 0)
	cv.add_child(_card_body)
	_card_fire = _label("", 12, FIRE)
	_card_fire.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_card_fire.custom_minimum_size = Vector2(230, 0)
	cv.add_child(_card_fire)

	_build_scan()

	_toast = _label("", 15, Color(1.0, 0.82, 0.55))
	_toast.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_toast.add_theme_constant_override("outline_size", 6)
	_toast.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_toast.hide()
	add_child(_toast)

	# The screen frame over everything, as the galaxy's (its joints where the edge pockets meet it).
	_frame_overlay = Control.new()
	_frame_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_frame_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_frame_overlay.draw.connect(_draw_frame)
	add_child(_frame_overlay)


const STRIP_GAP := 12.0 # between the weapons pocket and the hover card's or round box's corner


## Where the edge pockets sit (the galaxy's offsets: map_controls.gd, galaxy_bar.gd).
func _edge() -> float:
	var inset := get_theme_constant("inset", "Screen")
	return float(inset - 3) if inset > 0 else 6.0


func _layout() -> void:
	if _timeline == null:
		return
	# A theme without edge pockets (Glass: empty, no screen frame) gives the content pockets its
	# Pane, so the ship, its weapons and the round don't float on the battlefield.
	var bottom_variation: StringName = &"Pane" if _bridge() else &"BottomPocket"
	if _bottom.theme_type_variation != bottom_variation:
		_bottom.theme_type_variation = bottom_variation
		if not _bridge():
			_bottom.custom_minimum_size.x = 0.0
	for pocket: PanelContainer in [_timeline, _strip, _top_left, _console]:
		if pocket == null:
			continue
		var wanted: StringName = &"Pocket" if pocket == _timeline or (pocket == _top_left and _battle_layout != "clear") else &"BottomPocket"
		var bare := get_theme_stylebox("panel", wanted) is StyleBoxEmpty
		var variation: StringName = &"Pane" if bare else wanted
		if pocket.theme_type_variation != variation:
			pocket.theme_type_variation = variation
	var edge := _edge()
	var half_screen := size.x * 0.5
	# Initiative: at most half the screen, centred (owner 2026-11-22).
	var tl_chrome := _timeline.get_combined_minimum_size().x - _tl_scroll.get_combined_minimum_size().x
	var tl_room := maxf(half_screen - tl_chrome, 120.0)
	var tl_content: Vector2 = (_tl_scroll.get_child(0) as Control).get_combined_minimum_size()
	_tl_scroll.custom_minimum_size = Vector2(minf(tl_content.x, tl_room), tl_content.y)
	_timeline.reset_size()
	_timeline.position = Vector2(roundf((size.x - _timeline.size.x) / 2.0), edge)
	# The Options tab hangs from it (drawn under it); the flyout below the tab.
	_options_tab.reset_size()
	_options_tab.position = Vector2(roundf((size.x - _options_tab.size.x) / 2.0), _timeline.position.y + _timeline.size.y + _grow(_timeline, 3) - 4.0)
	_options_panel.reset_size()
	# Its top level with the initiative bar's bottom edge; the Options tab juts over it (owner
	# 2026-11-22).
	var out_y := _timeline.position.y + _timeline.size.y + _grow(_timeline, 3)
	var ko := clampf(_options_anim, 0.0, 1.0)
	_options_panel.position = Vector2(roundf((size.x - _options_panel.size.x) / 2.0), lerpf(out_y - _options_panel.size.y * 0.6, out_y, ko))
	_options_panel.modulate.a = ko
	# The weapons pocket, centred on the bottom edge: as wide as the room between the hover card's
	# corner and the round box's (the wider of the two, on both sides, with a gap), so every weapon's
	# status shows when it can. The arrows only come when they still don't all fit (owner
	# 2026-12-03: they showed even when the weapons fitted, and took the room that would have).
	var arrows := 0.0
	for a: Button in [_wp_left, _wp_right]:
		arrows += a.get_combined_minimum_size().x + float(_strip_row.get_theme_constant("separation"))
	var wp_chrome := _strip.get_combined_minimum_size().x - _wp_scroll.get_combined_minimum_size().x - (arrows if _wp_left.visible else 0.0)
	var side := maxf(_card.get_combined_minimum_size().x, _top_left.get_combined_minimum_size().x)
	# A narrow window: never below a usable width (the corner boxes overlap it then, as before).
	var strip_max := maxf(size.x - 2.0 * (edge + side + STRIP_GAP), minf(half_screen, 360.0))
	var wp_content := _strip_weapons.get_combined_minimum_size()
	var fits := wp_content.x <= strip_max - wp_chrome
	_wp_left.visible = not fits
	_wp_right.visible = not fits
	var wp_room := maxf(strip_max - wp_chrome - (0.0 if fits else arrows), 120.0)
	_wp_scroll.custom_minimum_size = Vector2(minf(wp_content.x, wp_room), wp_content.y)
	if fits:
		_wp_scroll.scroll_horizontal = 0
	_strip.reset_size()
	_strip.position = Vector2(roundf((size.x - _strip.size.x) / 2.0), size.y - edge - _strip.size.y)
	# Play-test item 49 (owner, 2026-12-01, clearviewborderbroke.png): with no ship of the player's
	# acting (the opponent's turn) the pocket had nothing in it, shrank to a sliver with its two joints
	# mid-bar, and the tab stood on nothing; then the pocket hides and the tab stands on the bottom bar.
	_strip.visible = not _bridge() and not _console_mode() and _strip_row.visible
	# The buttons' tab steps up from it (drawn under it), or from the bottom bar; as wide as the
	# ship's pocket (owner, 2026-12-17), never so narrow the buttons' names don't fit.
	var bottom_chrome := _bottom.get_combined_minimum_size().x - _actions_rows.get_combined_minimum_size().x
	var rows_width := CLEAR_BUTTONS_MIN
	if _strip.visible:
		rows_width = maxf(_strip.size.x - bottom_chrome, CLEAR_BUTTONS_MIN)
	if not is_equal_approx(_actions_rows.custom_minimum_size.x, rows_width):
		_actions_rows.custom_minimum_size.x = rows_width
	_bottom.reset_size()
	var tab_y := _strip.position.y - _grow(_strip, 1) - _bottom.size.y + 4.0 if _strip.visible else size.y - edge - _bottom.size.y
	_bottom.position = Vector2(roundf((size.x - _bottom.size.x) / 2.0), tab_y)
	# The missile warning slides up from behind the buttons' tab.
	if _warn_panel.visible:
		_warn_panel.reset_size()
		var tab_top := _bottom.position.y - _grow(_bottom, 1)
		_warn_panel.position = Vector2(roundf((size.x - _warn_panel.size.x) / 2.0), lerpf(tab_top + 4.0, tab_top - _warn_panel.size.y - 6.0, clampf(_warn_anim, 0.0, 1.0)))
	# The round box: in the player's bottom corner (attacking: right; defending: left), sharing the
	# bottom and that side's edge with the screen frame (owner 2026-11-22).
	var clear := 0.0
	if not tee.is_empty():
		var box := _top_left.get_theme_stylebox("panel")
		var inner := box.get_content_margin(SIDE_LEFT) if box != null else 0.0
		clear = maxf(0.0, 2.0 * float(tee.bar_center) + 12.0 - (edge + inner))
	var right_side := _bridge() or (_battle_layout == "clear" and _round_on_right())
	_round_margin.add_theme_constant_override("margin_left", 0 if right_side else int(clear))
	_round_margin.add_theme_constant_override("margin_right", int(clear) if right_side else 0)
	_top_left.reset_size()
	var x := size.x - edge - _top_left.size.x if right_side else edge
	_top_left.position = Vector2(x, size.y - edge - _top_left.size.y)
	_toast.position = Vector2(roundf((size.x - _toast.size.x) / 2.0), _options_tab.position.y + _options_tab.size.y + 12.0)
	# The scan panel: centred between the button frames (under the Options tab, above the
	# buttons' tab), its list capped to that room; it grows out of the scanned ship.
	if _scan_panel.visible:
		var room := _clear_area()
		var head := _scan_panel.get_combined_minimum_size().y - _scan_scroll.get_combined_minimum_size().y
		var body := _scan_body.get_combined_minimum_size()
		_scan_scroll.custom_minimum_size = Vector2(0, clampf(body.y, 40.0, maxf(room.size.y - head, 40.0)))
		_scan_panel.reset_size()
		var final := Vector2(roundf((size.x - _scan_panel.size.x) / 2.0), roundf(room.position.y + (room.size.y - _scan_panel.size.y) / 2.0))
		final.y = maxf(final.y, room.position.y)
		var k := clampf(_scan_anim, 0.0, 1.0)
		var grow := lerpf(0.08, 1.0, k)
		_scan_panel.pivot_offset = Vector2.ZERO
		_scan_panel.scale = Vector2(grow, grow)
		_scan_panel.position = (_scan_from - _scan_panel.size * grow / 2.0).lerp(final, k)
		_scan_panel.modulate.a = lerpf(0.2, 1.0, k)
	if _bridge():
		_layout_bridge()
	elif _console_mode():
		_layout_console()
	_frame_overlay.queue_redraw()


## How far a pocket's art reaches past its box on one side (Chrome's metal.gd `grow`: left, top,
## right, bottom), so a tab docked on it shows.
func _round_on_right() -> bool:
	return int(state.get("player", -1)) == int(state.get("attacker", -2))


func _grow(pocket: Control, side: int) -> float:
	var box := pocket.get_theme_stylebox("panel")
	if box != null and "grow" in box:
		return float(box.grow[side])
	return 0.0


func _draw_frame() -> void:
	if frame_style == null:
		return
	_frame_overlay.draw_style_box(frame_style, Rect2(Vector2.ZERO, _frame_overlay.size))
	if tee.is_empty():
		return
	var c: float = tee.bar_center
	# The edge pockets meet the screen frame (as the galaxy's bars do).
	for pocket: Control in [_timeline, _strip, _top_left]:
		if pocket == null or not pocket.visible:
			continue
		var r := pocket.get_rect()
		var top := pocket == _timeline
		if pocket == _top_left:
			_corner_tees(pocket, _bridge() or (_battle_layout == "clear" and _round_on_right()), _battle_layout != "clear")
			continue
		var xs := [r.position.x - _grow(pocket, 0) + c, r.end.x + _grow(pocket, 2) - c]
		for i in 2:
			if top:
				_weld(Vector2(xs[i], c), Weld.Side.TOP, Vector2.DOWN, _side_of(i))
			else:
				_weld(Vector2(xs[i], _frame_overlay.size.y - c), Weld.Side.BOTTOM, Vector2.UP, _side_of(i))
	# The tabs meet their pockets (owner 2026-11-22, ClearFieldBattleMarkup.png): the Options tab
	# hangs from the initiative bar's lower edge, the buttons' tab stands on the weapons pocket.
	if _options_tab.visible:
		var r := _options_tab.get_rect()
		var bar_y := _timeline.get_rect().end.y + _grow(_timeline, 3) - c
		var xs := [r.position.x - _grow(_options_tab, 0) + c, r.end.x + _grow(_options_tab, 2) - c]
		for i in 2:
			_weld(Vector2(xs[i], bar_y), Weld.Side.BOTTOM, Vector2.DOWN, _side_of(i))
	if _bridge():
		# The left column: the card from the top bar, the map on the bottom bar, one bar between
		# them meeting the side bar and the column's inner side.
		var card := _bridge_card.get_rect()
		var inner_x := card.end.x + _grow(_bridge_card, 2) - c
		_weld(Vector2(inner_x, c), Weld.Side.TOP, Vector2.DOWN, Weld.Side.RIGHT)
		_weld(Vector2(inner_x, _frame_overlay.size.y - c), Weld.Side.BOTTOM, Vector2.UP, Weld.Side.RIGHT)
		var join_y := _minimap.position.y - _grow(_minimap, 1) + c
		_weld(Vector2(c, join_y), Weld.Side.LEFT, Vector2.RIGHT, Weld.Side.TOP)
		_weld(Vector2(inner_x, join_y), Weld.Side.RIGHT, Vector2.LEFT, Weld.Side.TOP)
	if _console_mode() and _console.visible:
		# The console's top bar across the screen; Fleets standing on it; the partition between the
		# ship's side and the battle's.
		var top_y := _console.position.y - _grow(_console, 1) + c
		_weld(Vector2(c, top_y), Weld.Side.LEFT, Vector2.RIGHT, Weld.Side.TOP)
		_weld(Vector2(_frame_overlay.size.x - c, top_y), Weld.Side.RIGHT, Vector2.LEFT, Weld.Side.TOP)
		if _fleets_panel.visible:
			var fx := _fleets_panel.position.x - _grow(_fleets_panel, 0) + c
			_weld(Vector2(fx, c), Weld.Side.TOP, Vector2.DOWN, Weld.Side.LEFT)
			_weld(Vector2(fx, top_y), Weld.Side.TOP, Vector2.UP, Weld.Side.LEFT)
		if _console_rule.visible:
			var rx := _console_rule.get_global_rect().get_center().x - _frame_overlay.get_global_rect().position.x
			var bottom_y := _frame_overlay.size.y - c
			_draw_bar(Vector2(rx, top_y), Vector2(rx, bottom_y))
			_weld(Vector2(rx, top_y), Weld.Side.TOP, Vector2.DOWN, Weld.Side.LEFT) # _draw_bar's light
			_weld(Vector2(rx, bottom_y), Weld.Side.BOTTOM, Vector2.UP, Weld.Side.LEFT)
	if _bottom.visible and _strip.visible:
		var r := _bottom.get_rect()
		var bar_y := _strip.get_rect().position.y - _grow(_strip, 1) + c
		# Its sides on the readout's (item 88: as wide as it): one side bar down both, the readout's
		# top bar arriving at it from inside (owner, 2026-12-17: the joints were turned the wrong
		# way); a narrower pocket stands on that top bar.
		var sr := _strip.get_rect()
		var strip_x := [sr.position.x - _grow(_strip, 0) + c, sr.end.x + _grow(_strip, 2) - c]
		var sides := [r.position.x - _grow(_bottom, 0) + c, r.end.x + _grow(_bottom, 2) - c]
		for i in 2:
			if absf(float(sides[i]) - float(strip_x[i])) <= c:
				_weld(Vector2(strip_x[i], bar_y), _side_of(i), Vector2.RIGHT if i == 0 else Vector2.LEFT, Weld.Side.TOP)
			else:
				_weld(Vector2(sides[i], bar_y), Weld.Side.TOP, Vector2.UP, _side_of(i))
	elif _bottom.visible and _bottom.theme_type_variation == &"BottomPocket":
		# The tab on the bottom bar (item 49): its joints where its sides meet the bar.
		var r := _bottom.get_rect()
		var xs := [r.position.x - _grow(_bottom, 0) + c, r.end.x + _grow(_bottom, 2) - c]
		for i in 2:
			_weld(Vector2(xs[i], _frame_overlay.size.y - c), Weld.Side.BOTTOM, Vector2.UP, _side_of(i))


## A pocket in a corner of the screen frame: one joint on the top or bottom bar (its inner side), one
## on the side bar (its inner end). The bottom corners' side joints keep the round box's turns.
func _corner_tees(pocket: Control, right: bool, top: bool) -> void:
	var c: float = tee.bar_center
	var r := pocket.get_rect()
	var inner_x: float = r.position.x - _grow(pocket, 0) + c if right else r.end.x + _grow(pocket, 2) - c
	var inner_side := Weld.Side.LEFT if right else Weld.Side.RIGHT
	if top:
		_weld(Vector2(inner_x, c), Weld.Side.TOP, Vector2.DOWN, inner_side)
	else:
		_weld(Vector2(inner_x, _frame_overlay.size.y - c), Weld.Side.BOTTOM, Vector2.UP, inner_side)
	var end_y: float = r.end.y + _grow(pocket, 3) - c if top else r.position.y - _grow(pocket, 1) + c
	var side_x := _frame_overlay.size.x - c if right else c
	# The pocket meets the side bar from inside, its bottom bar (top corners) or top bar.
	_weld(Vector2(side_x, end_y), Weld.Side.RIGHT if right else Weld.Side.LEFT, Vector2.LEFT if right else Vector2.RIGHT,
		Weld.Side.BOTTOM if top else Weld.Side.TOP)


## How far two pockets' outer edges overlap so that their bars lie on one line (the bar's width).
func _shared_bar() -> float:
	return 0.0 if tee.is_empty() else 2.0 * float(tee.bar_center)


## A straight bar of the screen frame from `a` to `b` (vertical), cut from the frame art's side.
func _draw_bar(a: Vector2, b: Vector2) -> void:
	if frame_style == null or not ("texture" in frame_style) or frame_style.get("texture") == null:
		return
	var tex: Texture2D = frame_style.get("texture")
	var scale: float = frame_style.get("scale")
	var m: PackedInt32Array = frame_style.get("margins")
	var c: float = tee.bar_center
	var src := Rect2(0.0, float(m[1]), 2.0 * c / scale, float(tex.get_height() - m[1] - m[3]))
	_frame_overlay.draw_texture_rect_region(tex, Rect2(a.x - c, a.y, 2.0 * c, b.y - a.y), src)


## A welded joint (frame_weld.gd, owner 2026-12-18) where a bar arriving from `stem` (a unit
## direction from the meeting point `at`) meets a bar; each lit as the frame side it is drawn from
## (a pocket's left side as the frame's left, and so on), so the joint carries on both bars' light.
## Themes whose frame has no bar art keep their joint picture.
func _weld(at: Vector2, through: int, stem: Vector2, stem_side: int) -> void:
	if Weld.draw(_frame_overlay, frame_style, tee.bar_center, at, through, stem, stem_side):
		return
	if stem.y > 0.5:
		_draw_tee(at, true)
	elif stem.y < -0.5:
		_draw_tee(at, false)
	else:
		_draw_tee(at, false, PI / 2.0 if stem.x > 0.0 else -PI / 2.0)


## A pocket's left side (0) or right side (1), as the frame side whose light it has.
static func _side_of(i: int) -> int:
	return Weld.Side.LEFT if i == 0 else Weld.Side.RIGHT


## The theme's joint (its art is a bar arriving from above onto a horizontal bar), its meeting
## point at `at`: upside down (a bar leaving downward), or turned (a bar arriving from the side).
func _draw_tee(at: Vector2, upside_down: bool, turn := 0.0) -> void:
	var tex: Texture2D = tee.texture
	var scale: float = tee.scale
	var tsize := Vector2(tex.get_size()) * scale
	var anchor: Vector2 = tee.anchor * scale
	_frame_overlay.draw_set_transform(at, turn, Vector2(1.0, -1.0 if upside_down else 1.0))
	_frame_overlay.draw_texture_rect(tex, Rect2(-anchor, tsize), false)
	_frame_overlay.draw_set_transform(Vector2.ZERO)


# ---- Scrolling bars and the Options flyout (owner 2026-11-22) ----

## A galaxy arrow (arrow_button.gd) that scrolls a bar.
func _arrow(points_left: bool, tip: String, pressed: Callable) -> Button:
	var b: Button = preload("arrow_button.gd").new()
	b.points_left = points_left
	b.focus_mode = Control.FOCUS_NONE
	b.tooltip_text = tip
	b.pressed.connect(pressed)
	return b


func _scroll_max(sc: ScrollContainer) -> float:
	return maxf(0.0, sc.get_h_scroll_bar().max_value - sc.size.x)


## Smooth scrolling: the bar eases toward a goal (_process), so a long list shows which way it goes.
func _scroll_by(sc: ScrollContainer, pixels: float) -> void:
	var goal: float = _scroll_goal.get(sc, float(sc.scroll_horizontal))
	_scroll_goal[sc] = clampf(goal + pixels, 0.0, _scroll_max(sc))


func _ease_scrolls(delta: float) -> void:
	for sc: ScrollContainer in _scroll_goal.keys():
		var goal: float = clampf(_scroll_goal[sc], 0.0, _scroll_max(sc))
		var now := float(sc.scroll_horizontal)
		var next := lerpf(now, goal, minf(1.0, delta * 10.0))
		if absf(goal - next) < 1.0:
			next = goal
		sc.scroll_horizontal = int(roundf(next))


func _wheel_scroll(sc: ScrollContainer, event: InputEvent) -> bool:
	var button := event as InputEventMouseButton
	if button == null or not button.pressed:
		return false
	if button.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_LEFT]:
		_scroll_by(sc, -120)
	elif button.button_index in [MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_RIGHT]:
		_scroll_by(sc, 120)
	else:
		return false
	sc.accept_event()
	return true


var _tl_press := Vector2.INF


## The initiative bar: the wheel and its arrows scroll it, a drag pans it (owner 2026-11-22: "click
## to pan"), a click (no drag) on a chip centres the camera on that ship.
func _timeline_input(event: InputEvent, index: int) -> void:
	if _wheel_scroll(_tl_scroll, event):
		return
	var button := event as InputEventMouseButton
	if button != null and button.button_index == MOUSE_BUTTON_LEFT:
		if button.pressed:
			_tl_press = button.global_position
			_tl_dragged = false
		else:
			if not _tl_dragged and index >= 0 and _ships.has(index) and not _unseen(index): # item 98
				_cam_goal = _ships[index].shown
			_tl_press = Vector2.INF
		accept_event()
		return
	var motion := event as InputEventMouseMotion
	if motion != null and _tl_press != Vector2.INF:
		if _tl_dragged or motion.global_position.distance_to(_tl_press) > 6.0:
			_tl_dragged = true
			_scroll_goal.erase(_tl_scroll)
			_tl_scroll.scroll_horizontal -= int(motion.relative.x)
		accept_event()


## The weapons: the wheel scrolls, a drag scrolls, a click (no drag) on a chip cycles that weapon.
func _weapons_input(event: InputEvent, slot: int) -> void:
	if _wheel_scroll(_wp_scroll, event):
		return
	var button := event as InputEventMouseButton
	if button != null and button.button_index == MOUSE_BUTTON_LEFT:
		if button.pressed:
			_wp_press = button.global_position
			_wp_dragged = false
		else:
			if not _wp_dragged and slot >= 0 and _wp_press != Vector2.INF:
				_act({"action": "toggle_weapon", "slot": slot})
			_wp_press = Vector2.INF
		accept_event()
		return
	var motion := event as InputEventMouseMotion
	if motion != null and _wp_press != Vector2.INF:
		if _wp_dragged or motion.global_position.distance_to(_wp_press) > 6.0:
			_wp_dragged = true
			_scroll_goal.erase(_wp_scroll)
			_wp_scroll.scroll_horizontal -= int(motion.relative.x)
		accept_event()


## The flyout under the Options tab: every battle option (owner: "all the options we have/haven't
## discovered"), and the layout, as themes are for the galaxy.
var _options_anim := 0.0 # 0: tucked under the Options tab, 1: out


## The flyout slides down out from under the Options tab (as the galaxy's panes fly out).
func _open_options() -> void:
	_options_panel.show()
	_raise_options()
	var tween := create_tween()
	tween.tween_property(self, "_options_anim", 1.0, 0.18).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


## Three layers while the flyout is open (owner, 2026-12-17), top to bottom: the Options tab with
## the initiative bar it hangs from and the frame's joints, then the flyout, then every other panel
## (owner, 2026-12-15: it slid in behind the interface and its options landed behind panels; but on
## top of everything it covered its own tab).
func _raise_options() -> void:
	_options_panel.move_to_front()
	for c: Control in [_options_tab, _timeline, _frame_overlay]:
		if c != null:
			c.move_to_front()


## A panel added while the Options flyout is open goes under it.
func _on_child_added(node: Node) -> void:
	if node != _options_panel and node != _handover and _options_panel != null and _options_panel.visible and node.get_parent() == self:
		_raise_options.call_deferred()


func _close_options() -> void:
	var tween := create_tween()
	tween.tween_property(self, "_options_anim", 0.0, 0.14).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	tween.tween_callback(func():
		if _options_anim <= 0.0:
			_options_panel.hide()
			_lower_options())


## The flyout closed: the tab, the bar and the frame's joints back in their build order (the flyout
## under the tab, the frame over the hover card and toast), not over the scan panel and the rest.
func _lower_options() -> void:
	move_child(_options_panel, _top_left.get_index() + 1)
	move_child(_options_tab, _options_panel.get_index() + 1)
	move_child(_timeline, _options_tab.get_index() + 1)
	move_child(_frame_overlay, _toast.get_index() + 1)


func _build_options() -> void:
	_options_panel = _panel()
	_options_panel.hide()
	add_child(_options_panel)
	child_entered_tree.connect(_on_child_added)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	v.custom_minimum_size = Vector2(260, 0)
	_options_panel.add_child(v)
	var section := func(text: String):
		var l := _label(text)
		l.theme_type_variation = &"Section"
		v.add_child(l)
	# As the galaxy's Options (owner 2026-11-24): a setting's name in plain text with an ON/OFF
	# switch, and a drop-down where there are more than two choices.
	var toggle := func(text: String, tip: String, on: bool, changed: Callable) -> Button:
		var row := PanelContainer.new()
		row.theme_type_variation = &"Row"
		var line := HBoxContainer.new()
		row.add_child(line)
		var label := Label.new()
		label.text = text
		label.tooltip_text = tip
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.mouse_filter = Control.MOUSE_FILTER_PASS
		line.add_child(label)
		var b := Button.new()
		b.theme_type_variation = &"Toggle"
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(60, 26)
		b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		b.add_theme_font_size_override("font_size", 12)
		b.set_pressed_no_signal(on)
		b.text = "ON" if on else "OFF"
		b.tooltip_text = tip
		b.toggled.connect(func(now: bool): b.text = "ON" if now else "OFF")
		b.toggled.connect(changed)
		Themes.glowing(b)
		line.add_child(b)
		v.add_child(row)
		return b
	var pick := func(tip: String, names: Array, current: int, chosen: Callable) -> OptionButton:
		var o := OptionButton.new()
		o.focus_mode = Control.FOCUS_NONE
		o.custom_minimum_size = Vector2(0, 32)
		o.tooltip_text = tip
		for n in names:
			o.add_item(String(n))
		o.select(maxi(0, current))
		o.item_selected.connect(chosen)
		v.add_child(o)
		_option_picks.append(o)
		return o
	section.call("SHOW")
	_health_toggle = toggle.call("Health on every ship", "Shields and hull on every ship (hold Alt to see them for a moment)", _always_health,
		func(on: bool):
			_always_health = on
			_save_setting("always_show_health", on)
			for index in _ships.keys():
				_apply_shield(index, _ship(index)))
	toggle.call("Grid", "The battlefield's squares", _show_grid, func(on: bool):
		_show_grid = on
		_save_setting("show_grid", on)
		_backdrop.queue_redraw())
	toggle.call("Camera follows", "On the enemy's turn (and yours under Auto) the camera frames each move and shot. Off: the camera stays where you put it.", _camera_follow,
		func(on: bool):
			_camera_follow = on
			_save_setting("camera_follow", on))
	toggle.call("Moves always", "The acting ship's squares lit all the time, not only while the pointer is on the field", _always_moves,
		func(on: bool):
			_always_moves = on
			_save_setting("always_show_moves", on))
	toggle.call("Hotseat hand-over", "In a hotseat battle between two players, the field is covered when the other player's turn begins, until they take the seat and continue", _handover_on,
		func(on: bool):
			_handover_on = on
			_save_setting("hotseat_handover", on)
			if not on:
				close_handover())
	section.call("SHIP SPEED")
	_move_speed = clampi(int(_load_setting("move_speed", 1)), 0, MOVE_SPEEDS.size() - 1)
	pick.call("How fast ships move and turn (weapons keep the original's pace)", MOVE_SPEEDS.map(func(m: Array) -> String: return String(m[0])), _move_speed,
		func(i: int):
			_move_speed = i
			_save_setting("move_speed", i))
	# CAMERA SPEED (owner 2026-11-23: Instant ship speed left the camera gliding): the battle's own,
	# Galaxy (the default) follows the main Options' system zoom; saved as [combat] camera_time.
	section.call("CAMERA SPEED")
	var cam_now := float(_load_setting("camera_time", -1.0))
	var cam_index := 0
	for i in CAMERA_SPEEDS.size():
		if is_equal_approx(float(CAMERA_SPEEDS[i][1]), cam_now):
			cam_index = i
	pick.call("How long the camera takes to frame each move and shot (Galaxy: the main Options' system zoom)", CAMERA_SPEEDS.map(func(c: Array) -> String: return String(c[0])), cam_index,
		func(i: int):
			_save_setting("camera_time", float(CAMERA_SPEEDS[i][1]))
			_camera_time_read = -1.0) # read again at the next move
	# The original's x2 speed button (owner 2026-11-22: not exposed): weapons and effects play every
	# other frame, as the game's own setting (saved with the game's settings).
	section.call("COMBAT SPEED")
	_x2_pick = pick.call("The original's combat speed: Double plays weapons and effects at twice the pace", ["Normal", "Double"], 0,
		func(i: int): _set_speed_x2(i == 1))
	section.call("LAYOUT")
	_layout_pick = pick.call("The battle's layout: Clear Field keeps the field open; Bridge puts your ship's card and a map of the field on the left; Command Console puts your ship and its weapons along the bottom and both fleets on the right",
		LAYOUT_NAMES.values(), LAYOUT_NAMES.keys().find(String(_load_setting("layout", "clear"))),
		func(i: int): _set_battle_layout(String(LAYOUT_NAMES.keys()[i])))


## Straight bars (the timeline, the strip, the card): armour on top, shrinking to the centre;
## below it structure on the left and systems on the right, each empty at the centre.
func _bars_control(min_size: Vector2) -> Control:
	var c := Control.new()
	c.custom_minimum_size = min_size
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.set_meta("ship", {})
	c.add_to_group(BARS_GROUP)
	c.draw.connect(func():
		var ship: Dictionary = _view_ship(c.get_meta("ship"))
		if ship.is_empty():
			return
		var w := c.size.x
		var row := maxf(2.0, (c.size.y - 2.0) / 2.0)
		var a := _fraction(ship.get("armor", {}))
		var s := _fraction(ship.get("structure", {}))
		var y := _fraction(ship.get("systems", {}))
		c.draw_rect(Rect2(0, 0, w, row), TRACK_COLOR)
		c.draw_rect(Rect2(w * (1.0 - a) / 2.0, 0, w * a, row), ARMOR_COLOR)
		var half := w / 2.0 - 1.0
		c.draw_rect(Rect2(0, row + 2.0, half, row), TRACK_COLOR)
		c.draw_rect(Rect2(w / 2.0 + 1.0, row + 2.0, half, row), TRACK_COLOR)
		c.draw_rect(Rect2(half - half * s, row + 2.0, half * s, row), STRUCTURE_COLOR)
		c.draw_rect(Rect2(w / 2.0 + 1.0, row + 2.0, half * y, row), SYSTEMS_COLOR))
	return c


func _set_bars(c: Control, ship: Dictionary) -> void:
	c.set_meta("ship", ship)
	c.queue_redraw()


func _side_name(owner: int) -> String:
	if owner == int(state.get("attacker", -1)):
		return String(state.get("attacker_race", ""))
	return String(state.get("defender_race", ""))


func _refresh_hud() -> void:
	if state.is_empty():
		return
	var star := String(state.get("star", ""))
	_round_label.text = "Battle at " + star if star != "" else "Space combat"
	_round_number.text = "Round %d" % (int(state.get("round", 0)) + 1)
	var acting_ship := _ship(int(state.get("ship", -1)))
	_turn_label.visible = not acting_ship.is_empty()
	if not acting_ship.is_empty():
		_turn_label.text = "%s's turn" % _side_name(int(acting_ship.get("owner", -1)))
		# WP6.6: a network battle: the other human plays on their own machine.
		if bool(state.get("network", false)) and int(acting_ship.get("owner", -1)) != int(state.get("player", -1)):
			_turn_label.text += ", waiting"
		_turn_label.add_theme_color_override("font_color", _color(acting_ship))
	var mine := 0.0
	var theirs := 0.0
	var my_count := 0
	var their_count := 0
	var their_owner := -1
	var planet := false
	for ship: Dictionary in _ships_list():
		if not _alive(ship):
			continue
		var hp := float((ship.get("armor", {}) as Dictionary).get("now", 0)) + float((ship.get("structure", {}) as Dictionary).get("now", 0))
		if _mine(ship):
			mine += hp
			my_count += 1
		else:
			theirs += hp
			if bool(ship.get("planet", false)):
				planet = true
			else:
				their_count += 1
				their_owner = int(ship.get("owner", -1))
	var total := maxf(mine + theirs, 1.0)
	_strength_mine.size_flags_stretch_ratio = maxf(mine / total, 0.01)
	_strength_theirs.size_flags_stretch_ratio = maxf(theirs / total, 0.01)
	var my_color := MONSTER_COLOR
	var their_color := MONSTER_COLOR
	for ship: Dictionary in _ships_list():
		if _mine(ship):
			my_color = _color(ship)
		else:
			their_color = _color(ship)
	_strength_mine.color = my_color
	_strength_theirs.color = their_color
	var me := int(state.get("player", -1))
	if their_owner < 0:
		their_owner = int(state.get("defender", -1)) if me == int(state.get("attacker", -1)) else int(state.get("attacker", -1))
	_strength_label.text = "%s  %d ships          %s  %d%s" % [_side_name(me), my_count, _side_name(their_owner), their_count,
		" + colony" if planet else ""]
	var my_turn := _turn_shown()
	_wait_button.disabled = not my_turn or not bool(state.get("can_wait", true))
	_done_button.disabled = not my_turn
	_end_button.disabled = not my_turn
	var acting := _ship(int(state.get("ship", -1)))
	for item: String in ORDERS:
		var b: Button = _order_buttons[item]
		var reason := "" if my_turn else "Not your turn"
		if reason == "":
			reason = _order_reason(item, acting)
		b.disabled = reason != ""
		b.tooltip_text = reason if reason != "" else String(ORDER_TIPS[item])
	if not my_turn and _destruct_armed:
		_destruct_armed = false
		(_order_buttons.self_destruct as Button).text = _destruct_text()
	_auto_button.disabled = false # always reachable (owner 2026-11-22), whoever's turn it is
	_update_warning()
	if _auto_pending_on and _my_turn() and not _auto_mine():
		_auto_pending_on = false
		_act.call_deferred({"action": "auto"}) # asked for while the enemy moved
	if _auto_override >= 0 and (_auto_override == 1) == _auto_mine():
		_auto_override = -1 # the game's flag agrees
	_auto_button.set_pressed_no_signal(_auto_shown())
	Themes.glow(_auto_button)
	if _x2_override >= 0 and state.has("speedx2") and bool(state.speedx2) == (_x2_override == 1):
		_x2_override = -1
	if _x2_pick != null:
		_x2_pick.select(1 if _speedx2() else 0)
	_refresh_strip()
	_refresh_timeline()
	if _scan_ship >= 0 and _scan_panel.visible:
		_show_scan(_scan_ship)


func _arc_name(arc: int) -> String:
	return ARC_NAMES.get(arc, "arc %d" % arc)


## The acting ship's weapons as chips: lit while they can still fire this turn, dim once fired or
## switched off; with an enemy under the pointer, the ones that can hit it light up in fire colour
## (the legacy weapon list's lit lines). A click cycles ready, held, off.
## A weapon's modifications (WEAPON_MOD_* ids, the state's "mods"): Heavy Mount and Point Defense
## as a prefix on its name, the others as short tags after it, as the 1.50 community patch shows
## them (owner 2026-12-02); the Scan lists the game's own short tags (name_plural), as the original's.
const MOD_TAGS := {3: "AP", 4: "CO", 5: "NR", 6: "SP", 7: "AF", 8: "EN", 9: "MV", 10: "EC", 11: "HA", 12: "FS",
	13: "EG", 14: "OV"}
const MOD_HEAVY := 1
const MOD_POINT_DEFENSE := 2


func _mod_ids(weapon: Dictionary) -> Array:
	return (weapon.get("mods", []) as Array).map(func(m: Dictionary) -> int: return int(m.get("id", 0)))


## The name with its mount: "Heavy Fusion Beam", "PD Mass Driver".
func _weapon_title(weapon: Dictionary) -> String:
	var ids := _mod_ids(weapon)
	var prefix := "Heavy " if ids.has(MOD_HEAVY) else ("PD " if ids.has(MOD_POINT_DEFENSE) else "")
	return prefix + String(weapon.get("name", ""))


## The other modifications as tags: "AP SP".
func _weapon_tags(weapon: Dictionary) -> String:
	var tags: Array = []
	for id: int in _mod_ids(weapon):
		if MOD_TAGS.has(id):
			tags.append(MOD_TAGS[id])
	return " ".join(tags)


## Every modification by the game's short tag, as the original's Scan column: "Hv, AP", or "None".
func _weapon_mods_text(weapon: Dictionary) -> String:
	var names: Array = (weapon.get("mods", []) as Array).map(func(m: Dictionary) -> String: return String(m.get("name", "")))
	return ", ".join(names) if not names.is_empty() else "None"


## The hover text for a weapon: its full name, damage and modifications.
func _weapon_tip(weapon: Dictionary) -> String:
	var lines := [_weapon_title(weapon)]
	var low := int(weapon.get("damage_min", 0))
	var high := int(weapon.get("damage_max", 0))
	if high > 0:
		lines.append("Damage %d–%d" % [low, high] if high != low else "Damage %d" % high)
	lines.append("Modifications: " + _weapon_mods_text(weapon))
	return "\n".join(lines)


## A weapon's name with its tags after it, dimmer, for the compact weapon tables. `clip`: the name
## gives way in a fixed-width row (the Bridge card); without it the row is as wide as both (the
## strip's chips, owner 2026-12-02: "2 × Merc" was all that showed of a missile with every tag).
func _weapon_name_row(weapon: Dictionary, count: int, font_size: int, color: Color, clip := true) -> HBoxContainer:
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var name := _label("%d × %s" % [count, _weapon_name_text(weapon)], font_size, color)
	name.clip_text = clip
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name.size_flags_stretch_ratio = 3.0
	box.add_child(name)
	var tags := _weapon_tags(weapon)
	if tags != "":
		var t := _label(tags, maxi(font_size - 2, 9), DIM)
		t.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		box.add_child(t)
	return box


func _refresh_strip() -> void:
	_refresh_bridge()
	_refresh_console()
	var acting := _ship(int(state.get("ship", -1)))
	if not _alive(acting) or not _mine(acting):
		_strip_row.hide()
		return
	_strip_row.show()
	_strip_name.text = String(acting.get("name", ""))
	_strip_info.text = "%d moves   ·   marines %d" % [int(acting.get("moves", 0)), int(acting.get("marines", 0))]
	_set_bars(_strip_bars, acting)
	for child in _strip_weapons.get_children():
		_strip_weapons.remove_child(child) # out now: a freed chip lingering a frame doubled the width (flicker)
		child.queue_free()
	_weapon_chips.clear()
	var in_arc := _hover_reach()
	for weapon: Dictionary in acting.get("weapons", []):
		var slot := int(weapon.get("slot", 0))
		var count := int(weapon.get("count", 0))
		var targeted := _hover_targeted()
		var lit := targeted and in_arc.has(slot)
		var chip := _panel(&"RowOpen" if lit else &"Row")
		# Up to 8 weapon slots must fit: the theme's chip with tighter padding.
		var chip_box: StyleBox = chip.get_theme_stylebox("panel", &"RowOpen" if lit else &"Row")
		if chip_box != null:
			chip_box = chip_box.duplicate()
			chip_box.content_margin_left = 7
			chip_box.content_margin_right = 7
			chip_box.content_margin_top = 4
			chip_box.content_margin_bottom = 4
			chip.add_theme_stylebox_override("panel", chip_box)
		chip.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		chip.tooltip_text = "Click: ready, held (skips the next volley), off"
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", 0)
		chip.add_child(v)
		v.add_child(_weapon_name_row(weapon, count, 11, TEXT, false))
		chip.tooltip_text = _weapon_tip(weapon) + "\n\nClick: ready, held (skips the next volley), off"
		var info := _weapon_status(weapon, targeted, lit)
		var status := String(info[0])
		var line := _arc_name(int(weapon.get("arc", 0))) + " · " + status
		var status_label := _label(line, 10, FIRE if lit else (SYSTEMS_COLOR if status == "destroyed" else DIM))
		v.add_child(status_label)
		if info[1]:
			chip.modulate = Color(1, 1, 1, 0.5)
		chip.gui_input.connect(func(event: InputEvent): _weapons_input(event, slot if count > 0 else -1))
		_strip_weapons.add_child(chip)
		_weapon_chips[slot] = chip


## The acting ship's weapon slots that can hit `target` now (the state's "targets").
func _slots_against(target: int, kind := "slots") -> Dictionary:
	return _slots_in("targets", "ship", target, kind)


## The same for an enemy missile, torpedo or fighter stack (the state's "missile_targets").
func _slots_against_stack(stack: int, kind := "slots") -> Dictionary:
	return _slots_in("missile_targets", "stack", stack, kind)


func _slots_in(list: String, key: String, target: int, kind: String) -> Dictionary:
	var slots := {}
	for entry: Dictionary in state.get(list, []):
		if int(entry.get(key, -1)) == target:
			for slot in entry.get(kind, []):
				slots[int(slot)] = true
	return slots


## Why each weapon may not fire at the hovered enemy at all ({slot: text}, the state's "why").
func _hover_why() -> Dictionary:
	var list := "targets"
	var key := "ship"
	var target := _hover_ship
	if not (_hover_ship >= 0 and not _mine(_ship(_hover_ship))):
		list = "missile_targets"
		key = "stack"
		target = _hover_enemy_missile()
	var why := {}
	for entry: Dictionary in state.get(list, []):
		if int(entry.get(key, -1)) == target:
			for reason: Dictionary in entry.get("why", []):
				why[int(reason.get("slot", -1))] = String(reason.get("text", ""))
	return why


## Whether the pointer is on an enemy ship or an enemy stack (the weapon rows light for it).
func _hover_targeted() -> bool:
	return (_hover_ship >= 0 and not _mine(_ship(_hover_ship))) or _hover_enemy_missile() >= 0


## The acting ship's weapon slots of `kind` against the enemy ship or stack under the pointer.
func _hover_reach(kind := "slots") -> Dictionary:
	if _hover_ship >= 0 and not _mine(_ship(_hover_ship)):
		return _slots_against(_hover_ship, kind)
	if _hover_enemy_missile() >= 0:
		return _slots_against_stack(_hover_enemy_missile(), kind)
	return {}


## The fire line of the hovered enemy's card (ship or stack): what can fire at it, or why nothing can.
func _fire_line() -> String:
	var acting := _ship(int(state.get("ship", -1)))
	var slots := _hover_reach()
	var can := []
	for weapon: Dictionary in acting.get("weapons", []):
		if slots.has(int(weapon.get("slot", -1))):
			can.append("%d %s" % [int(weapon.get("count", 0)), String(weapon.get("name", ""))])
	# One line, the first that applies: something can fire at it; nothing on the ship can fire at
	# all; the weapons that could hit it are used up, or switched off; it's in stasis (a click
	# offers to release it); every ready weapon is barred for the same reason (a torpedo, a
	# monster); otherwise in general (the rows say why for each).
	if not can.is_empty():
		return "Click to fire: " + ", ".join(can)
	if _ready_count(acting) == 0:
		for weapon: Dictionary in acting.get("weapons", []):
			if int(weapon.get("count", 0)) > 0 and bool(weapon.get("spent", false)):
				return "Nothing left to fire this turn"
		for weapon: Dictionary in acting.get("weapons", []):
			if int(weapon.get("count", 0)) > 0:
				return "Every weapon is held or switched off"
		return "No weapons left"
	if not _hover_reach("spent").is_empty():
		return "Weapons that could hit it have fired"
	if not _hover_reach("off").is_empty():
		return "Weapons that could hit it are switched off"
	var why := _hover_why()
	var reasons := {}
	for weapon: Dictionary in acting.get("weapons", []):
		if int(weapon.get("count", 0)) > 0 and int(weapon.get("active", 1)) == 1 and not bool(weapon.get("spent", false)):
			reasons[String(why.get(int(weapon.get("slot", -1)), ""))] = true
	if reasons.has("target in stasis"):
		return "In stasis: click to release it"
	if reasons.size() == 1 and String(reasons.keys()[0]) != "":
		return "No ready weapon fires: " + String(reasons.keys()[0])
	return "No ready weapon can hit it from here"


var _tl_round := -1
var _tl_base: Array = [] # the round's whole order, as it stood at the round's start
var _tl_shown: Array = [] # the sequence the bar shows now
var _tl_bars := {} # ship -> its chip's bars (updated in place)
var _tl_split := -1 # where the next round begins in the bar


## The initiative bar (owner 2026-11-22): a fixed cycle of every live ship, the acting one first,
## then those still to act this round, then the ones that already acted in the round's order (they
## come round again); a destroyed ship leaves at once. Rebuilt only when that sequence changes.
func _refresh_timeline() -> void:
	var acting := int(state.get("ship", -1))
	var order: Array = []
	if acting >= 0 and _alive(_ship(acting)):
		order.append(acting)
	for index in state.get("order", []):
		var i := int(index)
		if i != acting and _alive(_ship(i)) and not order.has(i):
			order.append(i)
	var this_round := order.size() # the ships still to act this round; the rest come next round
	var round := int(state.get("round", 0))
	if round != _tl_round or _tl_base.is_empty():
		_tl_round = round
		_tl_base = order.duplicate() # the round's start: everyone is still to act
	for i in _tl_base:
		if _alive(_ship(int(i))) and not order.has(int(i)):
			order.append(int(i))
	for ship: Dictionary in _ships_list(): # anyone the round's start missed (never expected)
		var i := int(ship.i)
		if _alive(ship) and not order.has(i):
			order.append(i)
	if order == _tl_shown and this_round == _tl_split:
		for i in _tl_bars:
			_set_bars(_tl_bars[i], _ship(int(i)))
		return
	_tl_shown = order.duplicate()
	_tl_split = this_round
	_tl_bars.clear()
	for child in _timeline_row.get_children():
		_timeline_row.remove_child(child)
		child.queue_free()
	# Your run: the player's ships before the next enemy one (the bracket; WP3.9d lets you pick in it).
	var run := 0
	for index in order:
		if _mine(_ship(index)):
			run += 1
		else:
			break
	var bracket: HBoxContainer = null
	if run > 0 and _mine(_ship(order[0])):
		var frame := PanelContainer.new()
		frame.add_theme_stylebox_override("panel", _box(Color(AMBER, 0.08), AMBER, 6, 3.0, 2))
		bracket = HBoxContainer.new()
		bracket.add_theme_constant_override("separation", 4)
		frame.add_child(bracket)
		_timeline_row.add_child(frame)
	# Every ship still to act (owner 2026-11-22); the bar scrolls.
	for n in order.size():
		if n == this_round and n > 0:
			_timeline_row.add_child(_round_marker(round + 2)) # owner 2026-11-22: where the next round begins
		var chip := _chip(order[n], order[n] == acting)
		if bracket != null and n < run:
			bracket.add_child(chip)
		else:
			_timeline_row.add_child(chip)
	if acting != _tl_acting:
		_tl_acting = acting
		_scroll_goal.erase(_tl_scroll)
		_tl_scroll.scroll_horizontal = 0 # the acting ship in view


## The handoff to the next round in the initiative bar: a bright divider with the round's number.
func _round_marker(number: int) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 0)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	var line := ColorRect.new()
	line.color = AMBER
	line.custom_minimum_size = Vector2(3, 28)
	line.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(line)
	var label := _label("ROUND\n%d" % number, 10, AMBER)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(label)
	box.custom_minimum_size = Vector2(40, 0)
	return box


var _chip_waiting: Array = [] # [TextureRect, lbx, entry] whose picture hasn't arrived


func _fill_waiting_chips() -> void:
	if _chip_waiting.is_empty():
		return
	_chip_waiting = _chip_waiting.filter(func(w: Array) -> bool:
		if not is_instance_valid(w[0]):
			return false # a chip from an older bar
		var tex: Texture2D = art.texture(String(w[1]), int(w[2]), 0)
		if tex == null:
			return true
		(w[0] as TextureRect).texture = tex
		Globe.dress(w[0], String(w[1]), int(w[2]))
		return false)


func _chip(index: int, acting: bool) -> Control:
	var ship := _ship(index)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 3)
	var pic := _panel(&"RowOpen" if acting else &"Row")
	pic.mouse_filter = Control.MOUSE_FILTER_PASS
	# The side's colour as a thin line under the picture (the theme draws the frame).
	pic.custom_minimum_size = Vector2(46, 36)
	pic.tooltip_text = String(ship.get("name", ""))
	var rect := TextureRect.new()
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	rect.custom_minimum_size = Vector2(40, 30)
	var sprite_info: Dictionary = ship.get("sprite", {})
	rect.texture = art.texture(String(sprite_info.get("lbx", "")), int(sprite_info.get("entry", -1)), 0)
	Globe.dress(rect, String(sprite_info.get("lbx", "")), int(sprite_info.get("entry", -1))) # a planet's chip as its globe
	if rect.texture == null:
		# Its art still on the way: filled in when it arrives (the bar is rebuilt only when the
		# order changes; owner 2026-11-22: chips came up empty).
		_chip_waiting.append([rect, String(sprite_info.get("lbx", "")), int(sprite_info.get("entry", -1))])
	pic.add_child(rect)
	if ship.has("officer_level"):
		pic.tooltip_text += "\nLeader aboard, level %d" % (int(ship.officer_level) + 1)
		LEADER_STAR.add_to(rect, 16.0, 0.0, int(ship.officer_level))
	box.add_child(pic)
	var side := ColorRect.new()
	side.color = _color(ship)
	side.custom_minimum_size = Vector2(46, 2)
	side.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(side)
	var bars := _bars_control(Vector2(46, 6))
	_set_bars(bars, ship)
	box.add_child(bars)
	_tl_bars[index] = bars
	# The chip hovers its ship as the field does (owner 2026-11-22); a click centres the camera on it.
	box.mouse_filter = Control.MOUSE_FILTER_PASS
	box.mouse_entered.connect(func(): _chip_hover = index)
	box.mouse_exited.connect(func():
		if _chip_hover == index:
			_chip_hover = -1)
	box.gui_input.connect(func(event: InputEvent): _timeline_input(event, index))
	return box


func _place_card() -> void:
	# Command Console: the card lives in the console's own area, blank until the first hover, and
	# holds the last ship pointed at until the next (owner 2026-11-24, CommandConsolMarkup.png).
	var console := _console_mode()
	# A missile or fighter stack (either side's) under the pointer: its card, as the original's
	# missile status box (CMBTMIS::Draw_Missile_Status): the weapon, how many, and its target.
	var stack := _missile(_hover_missile) if _hover_ship < 0 and _hover_missile >= 0 and _menu_ship < 0 else {}
	var lit_stack := int(stack.get("i", -1)) if not stack.is_empty() and _hover_enemy_missile() >= 0 else -1
	if lit_stack != _lit_stack:
		_lit_stack = lit_stack
		_refresh_strip() # the weapon rows light for this stack, or stop
	if not stack.is_empty():
		_show_missile_card(stack, console)
		_size_card(console)
		return
	_card_bars.visible = true
	var shown := _hover_ship
	if console and (shown < 0 or _menu_ship >= 0):
		shown = _card_held
	var ship := _view_ship(_ship(shown))
	if not _alive(ship) or (_menu_ship >= 0 and not console):
		if console:
			_card_held = -1
			_card_box.visible = false
		if _card.visible:
			_card.hide()
			_refresh_strip()
		return
	var was_hidden: bool = int(_card.get_meta("ship", -1)) != _hover_ship or (not console and not _card.visible)
	_card.set_meta("ship", _hover_ship)
	if console:
		_card_held = shown
		_card_box.visible = true
		_card.hide()
	else:
		_card.show()
	_card_title.text = String(ship.get("name", "")) + ("" if _mine(ship) else "   ·   " + _side_name(int(ship.get("owner", -1))))
	_card_title.add_theme_color_override("font_color", AMBER if _mine(ship) else _color(ship).lightened(0.25))
	_set_bars(_card_bars, ship)
	var shield: Dictionary = ship.get("shield", {})
	var arcs: Array = shield.get("arcs", [0, 0, 0, 0])
	var armor: Dictionary = ship.get("armor", {})
	var structure: Dictionary = ship.get("structure", {})
	var systems: Dictionary = ship.get("systems", {})
	var lines := []
	if int(shield.get("layers", 0)) > 0:
		lines.append("Shields %d / %d / %d / %d  of %d  (front, right, rear, left)" % [int(arcs[0]), int(arcs[1]), int(arcs[2]), int(arcs[3]), int(shield.get("max", 0))])
	else:
		lines.append("Shields   down")
	lines.append("Armour %d / %d   Structure %d / %d" % [int(armor.get("now", 0)), int(armor.get("max", 0)), int(structure.get("now", 0)), int(structure.get("max", 0))])
	var sys_max := maxf(float(systems.get("max", 0)), 1.0)
	lines.append("Systems %d%%" % int(round(100.0 * float(systems.get("now", 0)) / sys_max)))
	var colony: Dictionary = ship.get("scan", {}).get("colony", {})
	if not colony.is_empty():
		lines.append_array(_colony_lines(colony))
	if _mine(ship):
		lines.append("%d moves" % int(ship.get("moves", 0)))
	_card_body.text = "\n".join(lines)
	_card_fire.text = ""
	if _turn_shown() and not _mine(ship) and shown == _hover_ship:
		_card_fire.text = _fire_line()
	_card_fire.visible = _card_fire.text != ""
	if was_hidden:
		_refresh_strip() # the chips (and the Bridge's and console's weapon rows) light for this target
	_size_card(console)



## The card's width and place (shared by a ship's card and a stack's).
func _size_card(console: bool) -> void:
	var inner_w := 230.0
	if console:
		# From the hover area's set width, never its current one: that one grows with the card, so
		# the card would widen itself every frame. Room is kept for the scroll bar a tall card
		# (a planet's) brings.
		var scroll_bar := _console_hover.get_v_scroll_bar().get_combined_minimum_size().x
		inner_w = maxf(_console_hover.custom_minimum_size.x - 14.0 - scroll_bar, 150.0)
	for c: Control in [_card_box, _card_bars, _card_body, _card_fire]:
		c.custom_minimum_size.x = inner_w
	if console:
		return
	_card.custom_minimum_size.x = 0.0
	_card.reset_size()
	# Docked in the bottom corner opposite the round box (owner 2026-11-22: beside the ship it
	# covered a large part of the battlefield).
	var inset := float(get_theme_constant("inset", "Screen"))
	var corner := inset if inset > 0.0 else 6.0
	var attacking := int(state.get("player", -1)) == int(state.get("attacker", -2))
	var x := corner if attacking else size.x - corner - _card.size.x
	_card.position = Vector2(x, size.y - corner - _card.size.y)
	if _bridge(): # always the bottom right corner (owner 2026-11-24)
		_card.position = Vector2(size.x - corner - _card.size.x, size.y - corner - _card.size.y)



## A missile or fighter stack's card: "4 Merculite Missiles · <owner>", its target (a ship, or a
## missile it's chasing), and on the player's turn, for an enemy stack, that a click fires at it.
func _show_missile_card(stack: Dictionary, console: bool) -> void:
	if console:
		_card_box.visible = true
		_card.hide()
	else:
		_card.show()
	_card.set_meta("ship", -1)
	var count := int(stack.get("count", 1))
	var owner := int(stack.get("owner", -1))
	var mine := owner == int(state.get("player", -2))
	var weapon := String(stack.get("name" if count == 1 else "name_plural", stack.get("name", "")))
	_card_title.text = "%d %s" % [count, weapon] + ("" if mine else "   ·   " + _side_name(owner))
	_card_title.add_theme_color_override("font_color", AMBER if mine else Color(FIRE).lightened(0.25))
	_card_bars.visible = false
	var target := int(stack.get("target", -1))
	var target_name := ""
	if bool(stack.get("target_missile", false)):
		var chased := _missile(target)
		if not chased.is_empty():
			target_name = String(chased.get("name", ""))
	else:
		target_name = String(_ship(target).get("name", ""))
	_card_body.text = "Target: " + (target_name if target_name != "" else "none")
	_card_fire.text = _fire_line() if _turn_shown() and not mine else ""
	_card_fire.visible = _card_fire.text != ""

## A colony's lines as the original's planet view lists them (owner 2026-11-23): its defences still
## standing (each goes when destroyed), then population, troops and tanks.
func _colony_lines(colony: Dictionary) -> Array:
	var names: Array = (colony.get("defences", []) as Array).map(func(d: Dictionary) -> String: return String(d.get("name", "")))
	var people := "%s %d" % [String(colony.get("pop_label", "Pop:")).strip_edges(), int(colony.get("pop", 0))]
	if int(colony.get("troops", 0)) > 0:
		people += "   %s %d" % [String(colony.get("troops_label", "Troops:")).strip_edges(), int(colony.troops)]
	if int(colony.get("tanks", 0)) > 0:
		people += "   %s %d" % [String(colony.get("tanks_label", "Tanks:")).strip_edges(), int(colony.tanks)]
	return ["Defenses: " + (", ".join(names) if not names.is_empty() else "none left"), people]


## The boarding popup (CMBTDRW1::Board_Popup): marines to send, 0 to half the ship's (rounded up),
## all by default; Raid, Capture or Cancel.
func _show_board_popup(target: int, most: int) -> void:
	if _board_panel != null:
		_board_panel.queue_free()
	_board_panel = _panel(&"Pane")
	add_child(_board_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	v.custom_minimum_size = Vector2(320, 0)
	_board_panel.add_child(v)
	var title := _label("Board the %s" % String(_ship(target).get("name", "ship")), 15)
	title.theme_type_variation = &"Section"
	v.add_child(title)
	var count := _label("", 13)
	var slider := HSlider.new()
	slider.min_value = 0
	slider.max_value = most
	slider.step = 1
	slider.value = most
	slider.custom_minimum_size = Vector2(300, 18)
	var show_count := func(value: float): count.text = "Marines to send: %d of %d" % [int(value), most]
	slider.value_changed.connect(show_count)
	show_count.call(slider.value)
	v.add_child(count)
	v.add_child(slider)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_child(row)
	var send := func(mode: int):
		_board_panel.queue_free()
		_board_panel = null
		_act({"action": "board", "target": target, "marines": int(slider.value), "mode": mode})
	var raid := _flat_button("Raid", "", func(): send.call(1))
	raid.tooltip_text = "Marines wreck a system aboard and come back"
	var capture := _flat_button("Capture", "", func(): send.call(2))
	capture.tooltip_text = "Marines fight the crew to take the ship"
	var cancel := _flat_button("Cancel", "", func():
		_board_panel.queue_free()
		_board_panel = null)
	for b: Button in [raid, capture, cancel]:
		b.custom_minimum_size = Vector2(90, 0)
		row.add_child(b)
	_board_panel.reset_size()
	_board_panel.position = ((size - _board_panel.size) / 2.0).floor()


func _show_toast(text: String, seconds := 3.0) -> void:
	_toast.text = text
	_toast.show()
	_toast_time = seconds



# ---- Scan ----

func _move_factor() -> float:
	# The original's x2 also hurried moves (cmbtmov1: drawn every sixth step).
	return float(MOVE_SPEEDS[_move_speed][1]) * (0.5 if _speedx2() else 1.0)


func _arm_scan() -> void:
	_scan_mode = true
	_show_toast("Scan: click any ship  (Esc cancels)", 4.0)


## The scan panel, modelled on the Ship Design panel (owner 2026-11-22): the name and side with a
## Close button; the hull, crew and officer; one frame with the systems (a glyph each: shield,
## armour, structure, computer, drive) beside a frame with the ship's picture and its pools; the
## combat values; the weapons as rows with their arc glyph; the specials. It grows out of the
## scanned ship to the middle of the screen, between the button frames.
const SCAN_WIDTH := 660.0
var _scan_anim := 1.0 # 0: at the ship, 1: in place (tweened when it opens)
var _scan_from := Vector2.ZERO # the scanned ship on screen when it opened
var _scan_picture: TextureRect
var _scan_systems: VBoxContainer
var _scan_values: Label


func _build_scan() -> void:
	_scan_panel = _panel()
	_scan_panel.hide()
	add_child(_scan_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	v.custom_minimum_size = Vector2(SCAN_WIDTH, 0)
	_scan_panel.add_child(v)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	v.add_child(head)
	_scan_title = _label("")
	_scan_title.theme_type_variation = &"Heading"
	_scan_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scan_title.clip_text = true
	head.add_child(_scan_title)
	var close := _flat_button("X", "Esc", _hide_scan)
	close.custom_minimum_size = Vector2(34, 30)
	head.add_child(close)
	_scan_sub = _label("", 0, DIM)
	v.add_child(_scan_sub)
	# The top: the systems' frame beside the picture's frame (the design panel's).
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 10)
	v.add_child(top)
	var systems_frame := _panel(&"Row")
	systems_frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(systems_frame)
	_scan_systems = VBoxContainer.new()
	_scan_systems.add_theme_constant_override("separation", 0)
	systems_frame.add_child(_scan_systems)
	var picture_frame := _panel(&"Row")
	picture_frame.custom_minimum_size = Vector2(190, 0)
	top.add_child(picture_frame)
	var pv := VBoxContainer.new()
	pv.add_theme_constant_override("separation", 4)
	picture_frame.add_child(pv)
	_scan_picture = TextureRect.new()
	_scan_picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_scan_picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_scan_picture.custom_minimum_size = Vector2(170, 110)
	pv.add_child(_scan_picture)
	# The shield's four arcs written round the picture (owner 2026-11-22): the nose points right, so
	# front at the right, rear at the left, the right arc below and the left above.
	var arcs_overlay := Control.new()
	arcs_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	arcs_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	arcs_overlay.draw.connect(func(): _draw_scan_arcs(arcs_overlay))
	_scan_picture.add_child(arcs_overlay)
	_scan_bars = _bars_control(Vector2(170, 10))
	pv.add_child(_scan_bars)
	_scan_values = _label("", 12, DIM)
	v.add_child(_scan_values)
	# Weapons and specials scroll; the panel never outgrows the room between the frames.
	_scan_scroll = ScrollContainer.new()
	_scan_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(_scan_scroll)
	_scan_body = VBoxContainer.new()
	_scan_body.add_theme_constant_override("separation", 4)
	_scan_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scan_scroll.add_child(_scan_body)


func _hide_scan() -> void:
	_scan_ship = -1
	if _scan_panel != null:
		_scan_panel.hide()


func _draw_scan_arcs(item: Control) -> void:
	var ship := _ship(_scan_ship)
	var shield: Dictionary = ship.get("shield", {})
	if int(shield.get("max", 0)) <= 0:
		return
	var arcs: Array = shield.get("arcs", [0, 0, 0, 0])
	var font := get_theme_default_font()
	var size_px := 13
	var c := item.size / 2.0
	var places := [Vector2(item.size.x - 4.0, c.y), Vector2(c.x, item.size.y - 2.0), Vector2(4.0, c.y), Vector2(c.x, 14.0)]
	for a in 4:
		var text := str(int(arcs[a]))
		var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px).x
		var at: Vector2 = places[a]
		var pos := Vector2(at.x - w / 2.0, at.y)
		if a == 0:
			pos.x = at.x - w
		elif a == 2:
			pos.x = at.x
		item.draw_string_outline(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px, 4, Color(0, 0, 0, 0.9))
		item.draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px, Color(0.6, 1.0, 0.8))


## A system's glyph (drawn in the label colour): shield, armor, structure, computer, drive.
func _glyph(kind: String) -> Control:
	var g := Control.new()
	g.custom_minimum_size = Vector2(20, 20)
	g.mouse_filter = Control.MOUSE_FILTER_IGNORE
	g.draw.connect(_draw_glyph.bind(g, kind))
	return g


func _draw_glyph(g: Control, kind: String) -> void:
	var c := g.size / 2.0
	var r := minf(g.size.x, g.size.y) * 0.42
	var ink := g.get_theme_color("font_color", "Label")
	match kind:
		"shield": # a shield's outline
			var pts := PackedVector2Array([c + Vector2(-r, -r * 0.8), c + Vector2(0, -r), c + Vector2(r, -r * 0.8), c + Vector2(r, 0),
				c + Vector2(0, r), c + Vector2(-r, 0), c + Vector2(-r, -r * 0.8)])
			g.draw_polyline(pts, ink, 1.5, true)
		"armor": # stacked plates
			for k in 3:
				var y := c.y - r + k * r * 0.75
				g.draw_rect(Rect2(Vector2(c.x - r, y), Vector2(r * 2.0, r * 0.55)), ink, false, 1.5)
		"structure": # a girder
			g.draw_rect(Rect2(c - Vector2(r, r * 0.6), Vector2(r * 2.0, r * 1.2)), ink, false, 1.5)
			g.draw_line(c + Vector2(-r, -r * 0.6), c + Vector2(0, r * 0.6), ink, 1.5, true)
			g.draw_line(c + Vector2(0, r * 0.6), c + Vector2(r, -r * 0.6), ink, 1.5, true)
		"computer": # a chip with pins
			g.draw_rect(Rect2(c - Vector2(r * 0.6, r * 0.6), Vector2(r * 1.2, r * 1.2)), ink, false, 1.5)
			for k in [-0.3, 0.3]:
				for side in [-1.0, 1.0]:
					g.draw_line(c + Vector2(r * k, side * r * 0.6), c + Vector2(r * k, side * r), ink, 1.5)
					g.draw_line(c + Vector2(side * r * 0.6, r * k), c + Vector2(side * r, r * k), ink, 1.5)
		"drive": # an exhaust flame behind a nozzle
			g.draw_colored_polygon(PackedVector2Array([c + Vector2(-r, -r * 0.5), c + Vector2(0, -r * 0.5), c + Vector2(0, r * 0.5),
				c + Vector2(-r, r * 0.5)]), Color(ink, 0.25))
			g.draw_polyline(PackedVector2Array([c + Vector2(0, -r * 0.5), c + Vector2(r, 0), c + Vector2(0, r * 0.5)]), ink, 1.5, true)


## A right click on `control` shows help record `topic` (as the design panel's rows do).
func _with_help(control: Control, topic: int) -> Control:
	if topic < 0:
		return control
	control.mouse_filter = Control.MOUSE_FILTER_STOP
	control.tooltip_text = "Right click: what it does"
	control.gui_input.connect(func(event: InputEvent):
		var b := event as InputEventMouseButton
		if b != null and b.pressed and b.button_index == MOUSE_BUTTON_RIGHT:
			help_requested.emit(topic, control)
			control.accept_event())
	return control


## One system line, as the design panel's: glyph, small dim title, the part, the detail at the right.
func _scan_line(kind: String, title: String, value: String, detail: String) -> Control:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 6)
	line.custom_minimum_size.y = 24
	line.add_child(_glyph(kind))
	var t := _label(title, 11, DIM)
	t.custom_minimum_size.x = 76
	line.add_child(t)
	var v := _label(value)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.clip_text = true
	v.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	line.add_child(v)
	var d := _label(detail, 12, DIM)
	d.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	line.add_child(d)
	return line


## The weapon slot's arc (combat data) as the arc glyph's (0 forward, 1 forward wide, 2 back wide,
## 3 back, 4 all round).
func _arc_glyph_index(arc: int) -> int:
	match arc:
		1:
			return 0
		2, 3:
			return 1
		4, 12:
			return 2
		8:
			return 3
	return 4


## The original's scan of `index`. Kept current while open (_refresh_hud).
func _show_scan(index: int) -> void:
	var ship := _ship(index)
	if not _alive(ship):
		_hide_scan()
		return
	var opening := not _scan_panel.visible or _scan_ship != index
	_scan_ship = index
	var scan: Dictionary = ship.get("scan", {})
	var mine := _mine(ship)
	_scan_title.text = String(ship.get("name", ""))
	if not mine:
		_scan_title.add_theme_color_override("font_color", _color(ship).lightened(0.25))
	else:
		_scan_title.remove_theme_color_override("font_color")
	var sub := []
	if not mine:
		sub.append(_side_name(int(ship.get("owner", -1))))
	for key in ["hull", "crew", "officer"]:
		if scan.has(key):
			sub.append(String(scan[key]))
	_scan_sub.text = "   ·   ".join(sub)
	var sprite_info: Dictionary = ship.get("sprite", {})
	_scan_picture.texture = art.texture(String(sprite_info.get("lbx", "")), int(sprite_info.get("entry", -1)), 0)
	Globe.dress(_scan_picture, String(sprite_info.get("lbx", "")), int(sprite_info.get("entry", -1)))
	_set_bars(_scan_bars, ship)
	for child in _scan_picture.get_children():
		(child as CanvasItem).queue_redraw()
	for child in _scan_systems.get_children():
		_scan_systems.remove_child(child)
		child.queue_free()
	var shield: Dictionary = ship.get("shield", {})
	var arcs: Array = shield.get("arcs", [0, 0, 0, 0])
	var armor: Dictionary = ship.get("armor", {})
	var structure: Dictionary = ship.get("structure", {})
	var shield_detail := "none" if int(shield.get("max", 0)) <= 0 else "max %d" % int(shield.get("max", 0)) # each arc's on the picture
	var helps: Dictionary = scan.get("help", {})
	_scan_systems.add_child(_with_help(_scan_line("shield", "SHIELD", String(scan.get("shield", "")), shield_detail), int(helps.get("shield", -1))))
	_scan_systems.add_child(_with_help(_scan_line("armor", "ARMOUR", String(scan.get("armor", "")), "%d / %d" % [int(armor.get("now", 0)), int(armor.get("max", 0))]), int(helps.get("armor", -1))))
	_scan_systems.add_child(_scan_line("structure", "STRUCTURE", "", "%d / %d" % [int(structure.get("now", 0)), int(structure.get("max", 0))]))
	_scan_systems.add_child(_with_help(_scan_line("computer", "COMPUTER", String(scan.get("computer", "")), "%s %d" % [String(scan.get("attack_label", "Beam OCV")), int(scan.get("attack", 0))]), int(helps.get("computer", -1))))
	if scan.has("drive"):
		_scan_systems.add_child(_with_help(_scan_line("drive", "DRIVE", String(scan.drive), "speed %d" % int(scan.get("speed", 0))), int(helps.get("drive", -1))))
	var values := ["%s %d" % [String(scan.get("defense_label", "Beam DCV")), int(scan.get("defense", 0))], "Missile evasion %d" % int(scan.get("evade", 0))]
	if int(ship.get("marines", 0)) > 0:
		values.append("Marines %d" % int(ship.get("marines", 0)))
	_scan_values.text = "      ".join(values)
	for child in _scan_body.get_children():
		_scan_body.remove_child(child)
		child.queue_free()
	for weapon: Dictionary in ship.get("weapons", []):
		var row := _panel(&"Row")
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 8)
		row.add_child(line)
		var glyph := preload("arc_glyph.gd").new()
		glyph.arc = _arc_glyph_index(int(weapon.get("arc", 0)))
		glyph.custom_minimum_size = Vector2(22, 22)
		glyph.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		line.add_child(glyph)
		var count := int(weapon.get("count", 0))
		var n := _label("%d×" % count, 0, AMBER)
		n.custom_minimum_size.x = 34
		line.add_child(n)
		var name := _label(_weapon_title(weapon), 0, SYSTEMS_COLOR if count == 0 else TEXT)
		name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(name)
		# The original's modifications column, every one by name.
		var mods := _label(_weapon_mods_text(weapon), 12, DIM)
		mods.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		mods.custom_minimum_size.x = 200
		mods.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		line.add_child(mods)
		row.tooltip_text = _weapon_tip(weapon)
		var ammo := int(weapon.get("ammo", 0))
		var detail := "" # the arc is the glyph's (owner 2026-11-22)
		if ammo > 0 and ammo < 99:
			detail = "%d left" % ammo
		if count == 0:
			detail = "destroyed"
		line.add_child(_label(detail, 12, DIM))
		_scan_body.add_child(_with_help(row, int(weapon.get("help", -1))))
	var colony: Dictionary = scan.get("colony", {})
	if not colony.is_empty():
		# The planet's defences still standing, and its people (the original's planet view).
		for defence: Dictionary in colony.get("defences", []):
			var row := _panel(&"Row")
			var line := HBoxContainer.new()
			row.add_child(line)
			var name := _label(String(defence.get("name", "")))
			name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			line.add_child(name)
			_scan_body.add_child(_with_help(row, int(defence.get("help", -1))))
		if (colony.get("defences", []) as Array).is_empty():
			_scan_body.add_child(_label("No defenses left", 0, DIM))
		_scan_body.add_child(_label(_colony_lines(colony)[1], 13, DIM))
	for special: Dictionary in scan.get("specials", []):
		var row := _panel(&"Row")
		var damaged := bool(special.get("damaged", false))
		var line := HBoxContainer.new()
		row.add_child(line)
		var name := _label(String(special.get("name", "")), 0, SYSTEMS_COLOR if damaged else TEXT)
		name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(name)
		if damaged:
			line.add_child(_label("damaged", 12, SYSTEMS_COLOR))
		_scan_body.add_child(_with_help(row, int(special.get("help", -1))))
	_scan_panel.show()
	_toast.hide()
	if opening:
		# Out of the scanned ship to its place.
		_scan_from = _to_screen(_ships[index].shown) if _ships.has(index) else size / 2.0
		_scan_anim = 0.0
		var tween := create_tween()
		tween.tween_property(self, "_scan_anim", 1.0, 0.22).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


# ---- Combat graphics: the specials (owner 2026-11-22; notes/antares/combat-effects-legacy.md) ----

const TICK_S := 0.055 # Release_Time(1)
const OWN_CLOAK_DARKNESS := 3.0 # the player's own cloaked ships (the original: 6 for every ship)
const TELEPORT_S := 2.5 # a teleport's dissolve out and in (together), as long as its sound (SOUND.LBX 55, loud to 2.7 s)
const SYNC_S := 0.033 # loops paced only by page flips: about two frames at 60 Hz
const SFX := "cmbtsfx.lbx"


## A ship's centre on the field (as shown).
func _centre(index: int) -> Vector2:
	if _ships.has(index):
		return _ships[index].shown
	return _center(_ship(index))


func _sound(id: int) -> void:
	if game != null and id >= 0:
		game.play_game_sound(id, -1, 0)


## The stasis ball's entry and flip for a ship (CMBTSPEC::Draw_Stasis_Ball): by size and the folded
## facing.
func _stasis_ball(index: int) -> Array:
	var ship := _ship(index)
	var size := int(ship.get("size", 0))
	var f := int(ship.get("facing", 0)) % 16
	var d := f
	var flip := Vector2.ONE
	if f >= 5 and f <= 8:
		d = 8 - f
		flip = Vector2(-1, 1)
	elif f >= 9 and f <= 12:
		d = f - 8
	elif f >= 13:
		d = 16 - f
		flip = Vector2(1, -1)
	var base := 53 if size == 0 else (58 if size <= 2 else (63 if size == 3 else 9))
	return [base + d, flip]


## The plasma web's entry and flip (CMBTSPEC::Draw_Plasma_Web).
func _web_sprite(index: int) -> Array:
	var ship := _ship(index)
	var size := int(ship.get("size", 0))
	var facing := int(ship.get("facing", 0)) % 16
	var sub := 4 if facing == 4 or facing == 12 else facing % 4
	var even := ((facing / 4) & 1) == 0
	var entry: int
	if size == 0:
		entry = 31 + sub if even else 35 - sub
	elif size <= 2:
		entry = 26 + sub if even else 30 - sub
	elif size == 3:
		entry = 21 + sub if even else 25 - sub
	else:
		entry = 21 + sub if even else 20 - sub
	var flip := Vector2(-1, 1) if facing / 4 == 1 else (Vector2(1, -1) if facing / 4 == 3 else Vector2.ONE)
	return [entry, flip]


## Plays a special as the original draws it; returns how long the rules wait.
func _play_special(event: Dictionary) -> float:
	var kind := String(event.get("kind", ""))
	var from := int(event.get("from", -1))
	var to := int(event.get("to", -1))
	var parts: Array = []
	var life := 0.0
	match kind:
		"stellar": # beam CMBTSFX 40 18 frames x 110 ms; impact 41 (glass) from beam frame 9
			parts.append({"type": "strip", "name": SFX, "entry": 40, "from": _centre(from), "to": _centre(to), "start": 0.0, "frame_time": 2 * TICK_S, "frames": 18})
			parts.append({"type": "anim", "name": SFX + "!glass=stellar", "entry": 41, "at": _centre(to), "start": 9 * 2 * TICK_S, "frame_time": 2 * TICK_S, "frames": 9})
			life = 18 * 2 * TICK_S
			parts.append({"type": "sound", "id": 20, "start": 0.0})
		"stasis": # beam CMBTSFX 1, 7 frames x 110 ms; then the ball grows over 10 x 55 ms
			parts.append({"type": "strip", "name": SFX, "entry": 1, "from": _centre(from), "to": _centre(to), "start": 0.0, "frame_time": 2 * TICK_S, "frames": 7})
			var ball: Array = _stasis_ball(to)
			parts.append({"type": "anim", "name": SFX + "!shield", "entry": ball[0], "flip": ball[1], "at": _centre(to), "start": 7 * 2 * TICK_S,
				"frame_time": 10 * TICK_S, "frames": 1, "grow": 10 * TICK_S})
			life = 7 * 2 * TICK_S + 10 * TICK_S
			parts.append({"type": "sound", "id": 10, "start": 0.0})
		"tractor": # CMBTSFX 2 frames 0-6 x 55 ms (then held, frame 6, as a lasting look)
			parts.append({"type": "strip", "name": SFX, "entry": 2, "from": _centre(from), "to": _centre(to), "start": 0.0, "frame_time": TICK_S, "frames": 7})
			life = 8 * TICK_S
		"plasma_web": # a ball (CMBTSFX 14) flies 6 px a frame, then the impact by size (glass)
			var a := _centre(from)
			var b := _centre(to)
			var fly := a.distance_to(b) / 6.0 * SYNC_S
			parts.append({"type": "proj", "name": SFX, "entry": 14, "from": a, "to": b, "start": 0.0, "dur": fly, "frame_time": SYNC_S, "frames": 12, "loop": true}) # turning all the way
			var size := int(_ship(to).get("size", 0))
			var impact := 36 if size == 0 else (37 if size <= 2 else (38 if size == 3 else 39))
			parts.append({"type": "anim", "name": SFX + "!glass=web", "entry": impact, "at": b, "start": fly, "frame_time": SYNC_S, "frames": 20})
			life = fly + 20 * SYNC_S
			parts.append({"type": "sound", "id": 0x1B, "start": 0.0})
		"black_hole": # CMBTSFX 47 frame i%3, 12 x 55 ms, the target end raised 8 px
			parts.append({"type": "strip", "name": SFX, "entry": 47, "from": _centre(from), "to": _centre(to) - Vector2(0, 8), "start": 0.0,
				"frame_time": TICK_S, "frames": 3, "loop": true})
			life = 12 * TICK_S
			parts.append({"type": "sound", "id": 10, "start": 0.0})
		"gyro": # CMBTSFX 8: frames 0-7 x 55 ms, then 8 x 110 ms cycling 5-7 while the target spins
			parts.append({"type": "strip", "name": SFX, "entry": 8, "from": _centre(from), "to": _centre(to), "start": 0.0, "frame_time": TICK_S, "frames": 8})
			parts.append({"type": "strip", "name": SFX, "entry": 8, "from": _centre(from), "to": _centre(to), "start": 8 * TICK_S, "frame_time": 2 * TICK_S,
				"frames": 3, "first": 5, "loop": true, "until": 8 * TICK_S + 16 * TICK_S})
			# The target turns a facing each 110 ms frame of the cycling beam (8 steps), then spins
			# the rolled rest one facing a screen refresh (the legacy loop draws each without a wait).
			var steps := int(event.get("steps", 8))
			parts.append({"type": "spin", "ship": to, "facing": int(event.get("facing", 0)), "steps": steps, "start": 8 * TICK_S,
				"frame_time": 2 * TICK_S, "fast": GYRO_SPIN_S})
			life = 8 * TICK_S + 16 * TICK_S + maxf(0.0, float(steps - 8)) * GYRO_SPIN_S
			parts.append({"type": "sound", "id": 11, "start": 0.0})
		"blast": # Do_Spherical_SFX: 0 flux, 1 pulsar (CMBTSFX 52 glass), 2 compressor (6), 3 drive (SPHERSFX 0), 4 quantum (1)
			print("combat: blast type %d from ship %d (sprite %s)" % [int(event.get("type", -1)), int(event.get("ship", -1)), _ships.has(int(event.get("ship", -1)))])
			var type := int(event.get("type", 1))
			var at := _centre(int(event.get("ship", -1)))
			var name := SFX + "!glass=pulsar"
			var entry := 52
			var frames := 11
			match type:
				2:
					name = SFX
					entry = 6
					frames = 12
				3:
					name = "sphersfx.lbx!glass=warp"
					entry = 0
					frames = 12
				4:
					name = "sphersfx.lbx!glass=warp"
					entry = 1
					frames = 23
			var source := int(event.get("ship", -1))
			if type >= 3 and _ships.has(source):
				# Draw_Ship_Collapsing: the dying ship under the blast, shrinking (100 % less 10 a
				# frame; the quantum detonator's 132 % less 8, capped at 99) and turning a facing a
				# frame, gone below 2 %.
				var e: Dictionary = _ships[source]
				parts.append({"type": "collapse", "ship": source, "start": 0.0, "frame_time": TICK_S, "scale0": 100 if type == 3 else 132,
					"less": 10 if type == 3 else 8, "at": at, "angle": e.angle, "tex": e.sprite.texture, "offset": e.sprite.offset + Vector2(e.get("pad", 0.0), e.get("pad", 0.0)),
					"scale": e.sprite.scale, "dur": (frames + 1) * TICK_S})
			parts.append({"type": "anim", "name": name, "entry": entry, "at": at, "start": 0.0, "frame_time": TICK_S, "frames": frames + 1})
			# Nearby ships shake (+-2 px) as the blast's front passes them.
			parts.append({"type": "shake", "blast": type, "source": source, "at": at, "start": 0.0, "frame_time": TICK_S, "dur": (frames + 1) * TICK_S})
			life = (frames + 1) * TICK_S
			parts.append({"type": "sound", "id": 0x14 if type <= 2 else (0x2F if type == 3 else 0x19), "start": 0.0})
			if _officer_cry.has(source):
				_officer_cry.erase(source)
				parts.append({"type": "sound", "id": 0x21, "start": 0.0})
			if type >= 3:
				parts.append({"type": "sound", "id": 8, "start": 0.0})
		"lightning": # CMBTSFX 0 on the defending ship, 15 x 55 ms
			parts.append({"type": "anim", "name": SFX, "entry": 0, "at": _centre(int(event.get("ship", -1))), "start": 0.0, "frame_time": TICK_S,
				"frames": 7, "loop": true, "until": 15 * TICK_S})
			life = 15 * TICK_S
			parts.append({"type": "sound", "id": 4, "start": 0.0})
		"anti_missile": # a rocket from the ship to the stack, 20 px a frame x 55 ms
			var a := _centre(int(event.get("ship", -1)))
			var b := _stack_point(int(event.get("stack", -1)), a)
			var fly := maxf(a.distance_to(b) / 20.0, 1.0) * TICK_S
			parts.append({"type": "rocket", "from": a, "to": b, "start": 0.0, "dur": fly})
			life = fly
		"missile_kill": # CMBTSFX 7 at the stack, 7 x 55 ms
			var at := _stack_point(int(event.get("stack", -1)), Vector2.ZERO)
			parts.append({"type": "anim", "name": SFX, "entry": 7, "at": at, "start": 0.0, "frame_time": TICK_S, "frames": 7})
			life = 7 * TICK_S
			parts.append({"type": "sound", "id": 0x1c, "start": 0.0})
		"bombs": # CMBTMISL 144+facing flies 6 px a frame, then CMBTSFX 7 on the planet
			var a := _centre(from)
			var b := _centre(to)
			var travel := b - a
			var facing := posmod(int(round(-travel.angle() / (PI / 8.0))), 16)
			var fly := maxf(a.distance_to(b) / 6.0, 1.0) * TICK_S * 0.5
			parts.append({"type": "proj", "name": "cmbtmisl.lbx", "entry": 144 + facing, "from": a, "to": b, "start": 0.0, "dur": fly, "frame_time": TICK_S, "frames": 1})
			parts.append({"type": "anim", "name": SFX, "entry": 7, "at": b, "start": fly, "frame_time": TICK_S, "frames": 7})
			life = fly + 7 * TICK_S
			parts.append({"type": "sound", "id": 24, "start": 0.0})
		"retreat": # the portal (CMBTSFX 42, 20 x 55 ms) ahead of the ship; the ship slides in and goes
			var index := int(event.get("ship", -1))
			var at := _centre(index)
			var attacker := int(_ship(index).get("owner", -1)) == int(state.get("attacker", -2))
			var ahead := Vector2(-1.0 if attacker else 1.0, 0.0) * (_radius(index) + 40.0)
			# Play-test item 54 (owner, 2026-12-03): split along its vertical seam, the far half (the
			# way the ship leaves) over the ship and the near half under it, so the ship passes through.
			parts.append({"type": "anim", "name": SFX, "entry": 42, "at": at + ahead, "start": 0.0, "frame_time": TICK_S, "frames": 20,
				"split": 1.0 if ahead.x > 0.0 else -1.0})
			# Play-test item 50 (owner, 2026-12-01: "instead of moving through it like a portal, they just
			# fade out as they approach it"): solid while it slides into the portal's centre, then gone
			# inside it quickly; the portal plays on and closes.
			# Item 54: the portal shows for about 12 of its 20 frames, so the ship is in by then.
			# The ship is clipped at the portal's centre line (combat_shield.gdshader clip_plane), so it
			# slides right through in 10 ticks, everything past the line inside the portal.
			var through := ahead + ahead.normalized() * (_radius(index) * 1.2 + 4.0)
			parts.append({"type": "slide", "ship": index, "start": 0.0, "dur": 10 * TICK_S, "slide": through,
				"clip_at": at + ahead, "clip_dir": ahead.normalized()})
			parts.append({"type": "fade", "ship": index, "start": 9 * TICK_S, "dur": 2 * TICK_S})
			life = 20 * TICK_S
			parts.append({"type": "sound", "id": 52, "start": 0.0})
		"teleport": # the ship dissolves at its old place and forms at the new (10 steps each way)
			var index := int(event.get("ship", -1))
			var off := _center(_ship(index)) - Vector2(float(_ship(index).get("x", 0)), float(_ship(index).get("y", 0))) * SQUARE
			# TELEPORT_S each way, together: as long as its sound (owner 2026-12-18: over well before it).
			# Was 10 frames of 33 ms (owner 2026-11-23: the Loknar's ship just popped from place to place),
			# then 0.7 s.
			# Item 83 (owner, 2026-12-18: the ship just appeared at its new place): the event comes before
			# the game moves the ship, so the ship itself still stands at its old place. It dissolves
			# there as a picture, forms at the new place as another, and the ship itself waits hidden
			# and is then put down at the new place (not eased across the field) until the state agrees.
			# Until the effect starts, the ship stays as it was at its old place.
			var dest := Vector2(float(event.get("x1", 0)), float(event.get("y1", 0))) * SQUARE + off
			parts.append({"type": "ghost", "ship": index, "at": Vector2(float(event.get("x0", 0)), float(event.get("y0", 0))) * SQUARE + off,
				"start": 0.0, "dur": TELEPORT_S, "out": true})
			parts.append({"type": "ghost", "ship": index, "at": dest, "start": 0.0, "dur": TELEPORT_S, "out": false})
			_teleports[index] = {"dest": dest, "cell": Vector2i(int(event.get("x1", 0)), int(event.get("y1", 0))),
				"since": Time.get_ticks_msec()}
			life = TELEPORT_S + 0.1
			parts.append({"type": "sound", "id": 0x37, "start": 0.0})
		"cloak": # Draw_Cloak: the ship darkens (on, phase out) or brightens (off, phase in)
			var index := int(event.get("ship", -1))
			var k := int(event.get("cloak_type", 1)) # "kind" is the event's own
			var steps := 24 if k == 1 or k == 2 else (60 if k == 4 else 36)
			parts.append({"type": "cloak", "ship": index, "start": 0.0, "dur": steps * TICK_S, "step": TICK_S, "steps": steps, "mode": k})
			life = steps * TICK_S
			parts.append({"type": "sound", "id": 10, "start": 0.0})
		"fighters": # Fighter_Combat_SFX: the stack stays drawn while each picture fires at the target
			var stack := int(event.get("stack", -1))
			var target := _centre(to)
			var info: Dictionary = _last_missiles.get(stack, {})
			life = 8 * TICK_S
			if info.is_empty():
				var origin := Vector2(float(event.get("x", 0)), float(event.get("y", 0)))
				parts.append({"type": "bolt", "from": origin, "to": target, "start": 0.0, "dur": 5 * TICK_S})
			else:
				# The rules took the stack out of play before posting its attack (cmbtmis.cpp): drawn
				# from its last state (owner 2026-11-22: fighters vanished over their target).
				var at := Vector2(float(info.get("x", 0)), float(info.get("y", 0)))
				parts.append({"type": "flyer", "missile": info, "at": at, "start": 0.0, "dur": life})
				var pictures: Array = info.get("pictures", [[0, 0]])
				for n in pictures.size():
					var p: Array = pictures[n]
					var picture_at := at + Vector2(float(p[0]), float(p[1])) + Vector2(10, 10)
					parts.append({"type": "bolt", "from": picture_at, "to": target, "start": float(n % 3) * TICK_S, "dur": 5 * TICK_S})
	return _add_sfx(parts, life)


## Adds a special's parts as one effect (at the x2 speed every time is halved: the legacy loops
## step two frames); returns its length.
func _add_sfx(parts: Array, life: float) -> float:
	if parts.is_empty():
		return 0.0
	if _speedx2():
		for part: Dictionary in parts:
			for key in ["start", "frame_time", "dur", "until", "grow", "fast"]:
				if part.has(key):
					part[key] = float(part[key]) * 0.5
		life *= 0.5
	# Like a volley, the effect (and the rules) wait for its art (owner 2026-11-22: Doom Stars
	# vanished with no explosion: the quantum detonator's 23 big frames weren't here yet, and the
	# collapse had already hidden the ship).
	var missing: Array = []
	for part: Dictionary in parts:
		if part.has("name") and art.sprite(String(part.name), int(part.entry)).is_empty():
			missing.append([String(part.name), int(part.entry)])
	if not missing.is_empty():
		_art_wait = missing
		_art_hold = 0.0001
	_effects.append({"kind": "sfx", "t": 0.0, "life": life, "parts": parts})
	return life


var _death_played := {} # ship index -> its death is drawn (the destroyed event's)
var _last_missiles := {} # stack index -> its last state (an attacking fighter stack has left the state)
var _officer_cry := {} # ship index -> its officer's cry (sound 0x21) plays with its death, then erased
var _teleports := {} # ship index -> {dest, cell, since}: a teleport's ship, held at its new place once formed (item 83)
var _gone := {} # ship index -> hidden by its death (owner 2026-11-22: a drive overload's ship came back for a frame)


## A ship's death (CMBTSPEC::Destroy_Ship_FX): a monster's own animation (CMBTSFX 0x45-0x4E, its
## facing's 16 frames: shrinking to a point, then a twinkle), a drive or quantum-detonator death
## (the blast event that follows draws it), else the explosion by size.
func _play_death(event: Dictionary) -> float:
	var index := int(event.get("ship", -1))
	print("combat: ship %d (%s, size %d) destroyed: death %d%s, sprite %s, already played %s" % [index, String(_ship(index).get("name", "?")),
		int(event.get("size", -1)), int(event.get("death", 1)), (" monster entry %d" % int(event.monster_entry)) if event.has("monster_entry") else "",
		_ships.has(index), _death_played.has(index)])
	if index < 0 or _death_played.has(index):
		return 0.0
	_death_played[index] = true
	var at := _centre(index)
	if event.has("monster_entry"):
		var entry := int(event.monster_entry)
		if entry < 0:
			return 0.0
		var facing := int(event.get("facing", 0)) % 16
		var quadrant := (facing - 1) / 4 # C's division: facing 0 is in the first quadrant
		var dir := facing
		var flip := Vector2.ONE
		match quadrant:
			1:
				dir = 8 - facing
				flip = Vector2(-1, 1)
			2:
				dir = facing - 8
				flip = Vector2(-1, -1)
			3:
				dir = 16 - facing
				flip = Vector2(1, -1)
		var parts: Array = [{"type": "anim", "name": SFX, "entry": entry, "at": at, "start": 0.0, "frame_time": TICK_S, "frames": 16,
			"first": dir * 16, "flip": flip}, {"type": "hide", "ship": index, "start": 0.0, "dur": 16 * TICK_S}]
		if int(event.get("monster_sound", -1)) >= 0:
			parts.append({"type": "sound", "id": int(event.monster_sound), "start": 0.0})
		return _add_sfx(parts, 16 * TICK_S)
	if bool(event.get("officer_sound", false)):
		_officer_cry[index] = true # Play_Leader_Death_SFX: with the explosion, or the blast that follows
	if int(event.get("death", 1)) != 1:
		return 0.0 # Do_Spherical_SFX: the blast event that follows
	return _play_explosion(index, at, int(event.get("size", 0)))


## Destroy_Ship_FX's explosion: CMBTSFX 3 (size 0, 18 frames), 4 (sizes 1-2), 5 (3-5; 12 frames),
## 55 ms a frame, the ship gone from the middle frame; Play_Ship_Explosion_SFX's sound.
var explosions_played := {} # ship index -> true (the smokes)


func _play_explosion(index: int, at: Vector2, size: int) -> float:
	explosions_played[index] = true
	var entry := 3 if size == 0 else (4 if size <= 2 else 5)
	var frames := 18 if entry == 3 else 12
	var parts: Array = [{"type": "anim", "name": SFX, "entry": entry, "at": at, "start": 0.0, "frame_time": TICK_S, "frames": frames},
		{"type": "hide", "ship": index, "start": float(frames / 2) * TICK_S, "dur": float(frames) * TICK_S}]
	var pick := randi_range(1, 3) + size - 1
	if pick == 0:
		parts.append({"type": "sound", "id": 0x1d, "start": 0.0})
	elif pick == 5:
		parts.append({"type": "sound", "id": 0x1e, "start": 0.0})
		parts.append({"type": "sound", "id": 0x2b, "start": 0.0})
	else:
		parts.append({"type": "sound", "id": 0x18, "start": 0.0})
	if _officer_cry.has(index):
		_officer_cry.erase(index)
		parts.append({"type": "sound", "id": 0x21, "start": 0.0})
	return _add_sfx(parts, float(frames) * TICK_S)


## A missile stack's point (the state's), else `fallback`.
func _stack_point(stack: int, fallback: Vector2) -> Vector2:
	for missile: Dictionary in state.get("missiles", []):
		if int(missile.get("i", -1)) == stack:
			return Vector2(float(missile.get("x", 0)), float(missile.get("y", 0)))
	return fallback


## Item 54: the near half of each split effect (a retreat portal), under the ships.
func _draw_under() -> void:
	for effect: Dictionary in _effects:
		if String(effect.kind) != "sfx":
			continue
		var t: float = effect.t
		for part: Dictionary in effect.parts:
			if not part.has("split") or String(part.type) != "anim":
				continue
			var local := t - float(part.get("start", 0.0))
			if local < 0.0:
				continue
			var name := String(part.name)
			var entry := int(part.entry)
			var s: Dictionary = art.sprite(name, entry)
			if s.is_empty():
				continue
			var step := int(local / float(part.get("frame_time", TICK_S)))
			var frames := int(part.get("frames", s.frames.size()))
			if step >= frames:
				continue
			var frame := clampi(int(part.get("first", 0)) + step, 0, s.frames.size() - 1)
			var box: Vector2 = s.size
			_under.draw_set_transform(part.at, 0.0, part.get("flip", Vector2.ONE))
			_draw_half(_under, name, entry, frame, -box / 2.0, -float(part.split)) # the near half
			_under.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## One half of a sprite's frame, split at the sprite's vertical centre line: `side` > 0 the right
## half, < 0 the left (art.draw's placement otherwise).
func _draw_half(item: CanvasItem, lbx: String, entry: int, frame: int, top_left: Vector2, side: float) -> void:
	var s: Dictionary = art.sprite(lbx, entry)
	if s.is_empty():
		return
	var i := posmod(frame, s.frames.size())
	var tex: Texture2D = s.frames[i]
	var at: Vector2 = top_left + s.origins[i]
	var full: Vector2 = Vector2(tex.get_width(), tex.get_height()) / float(s.scale)
	# The seam is the whole sprite's centre (top_left is -box/2 from the effect's point), in this
	# frame's own pixels: frames can be trimmed and offset by their origin.
	var seam: float = clampf(-top_left.x - (s.origins[i] as Vector2).x, 0.0, full.x)
	var k := seam / maxf(full.x, 0.001)
	var tw := float(tex.get_width())
	if side > 0.0:
		item.draw_texture_rect_region(tex, Rect2(at + Vector2(seam, 0.0), Vector2(full.x - seam, full.y)),
			Rect2(tw * k, 0.0, tw * (1.0 - k), tex.get_height()))
	else:
		item.draw_texture_rect_region(tex, Rect2(at, Vector2(seam, full.y)), Rect2(0.0, 0.0, tw * k, tex.get_height()))


func _draw_sfx(effect: Dictionary) -> void:
	var t: float = effect.t
	for part: Dictionary in effect.parts:
		var local := t - float(part.get("start", 0.0))
		if local < 0.0 or (part.has("until") and t > float(part.until)):
			continue
		match String(part.type):
			"anim", "strip", "proj":
				var name := String(part.name)
				var entry := int(part.entry)
				var s: Dictionary = art.sprite(name, entry)
				if s.is_empty():
					continue
				var count: int = s.frames.size()
				var step := int(local / float(part.get("frame_time", TICK_S)))
				var frames := int(part.get("frames", count))
				var frame: int
				if bool(part.get("loop", false)):
					frame = int(part.get("first", 0)) + step % maxi(mini(frames, count - int(part.get("first", 0))), 1)
				else:
					if step >= frames and String(part.type) == "anim" and not part.has("grow"):
						continue # played out
					frame = int(part.get("first", 0)) + mini(step, frames - 1)
				frame = clampi(frame, 0, count - 1)
				var box: Vector2 = s.size
				if String(part.type) == "anim":
					var scale := 1.0
					if part.has("grow"):
						scale = clampf(local / float(part.grow), 0.0, 1.0) * 0.9 + 0.1
					var flip: Vector2 = part.get("flip", Vector2.ONE)
					_marks.draw_set_transform(part.at, 0.0, flip * scale)
					if part.has("split"):
						_draw_half(_marks, name, entry, frame, -box / 2.0, float(part.split)) # the far half
					else:
						art.draw(_marks, name, entry, frame, -box / 2.0, 1.0)
					_marks.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
				elif String(part.type) == "strip":
					# Draw_Bitmap_Line: the strip stretched along the line, centred on its middle.
					var a: Vector2 = part.from
					var b: Vector2 = part.to
					var length := a.distance_to(b)
					if length < 1.0:
						continue
					_marks.draw_set_transform((a + b) / 2.0, (b - a).angle(), Vector2(length / box.x, 1.0))
					art.draw(_marks, name, entry, frame, -box / 2.0, 1.0)
					_marks.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
				else: # a projectile along its path
					var k := clampf(local / maxf(float(part.dur), 0.001), 0.0, 1.0)
					if k >= 1.0:
						continue
					var at := (part.from as Vector2).lerp(part.to, k)
					art.draw(_marks, name, entry, frame, at - box / 2.0, 1.0)
			"rocket":
				var k := clampf(local / maxf(float(part.dur), 0.001), 0.0, 1.0)
				if k < 1.0:
					var at := (part.from as Vector2).lerp(part.to, k)
					_marks.draw_rect(Rect2(at - Vector2(1.5, 1.5), Vector2(3, 3)), Color(1.0, 0.85, 0.5))
			"bolt":
				var k := clampf(local / maxf(float(part.dur), 0.001), 0.0, 1.0)
				if k < 1.0:
					var fade := 1.0 - k
					_marks.draw_line(part.from, part.to, Color(1.0, 0.45, 0.3, 0.35 * fade), 3.0 / _zoom)
					_marks.draw_line(part.from, part.to, Color(1.0, 0.85, 0.7, 0.9 * fade), 1.2 / _zoom)
			"flyer": # an attacking stack, no longer in the state
				if local < float(part.dur):
					_draw_flyer(part.missile, part.at)
			"collapse": # Draw_Ship_Collapsing: shrinking and turning a facing a frame under the blast
				var frame := int(local / maxf(float(part.frame_time), 0.001))
				var pct := mini(int(part.scale0) - int(part.less) * frame, 99)
				var tex: Texture2D = part.get("tex")
				if pct >= 2 and tex != null:
					_marks.draw_set_transform(part.at, float(part.angle) - float(frame) * PI / 8.0, (part.scale as Vector2) * (float(pct) / 100.0))
					_marks.draw_texture(tex, part.offset)
					_marks.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
			"ghost": # the ship's picture dissolving at its old place ("out") or forming at its new one
				var index := int(part.ship)
				if _ships.has(index) and local >= 0.0 and local < float(part.dur):
					var e: Dictionary = _ships[index]
					var tex: Texture2D = e.sprite.texture
					var k := local / float(part.dur)
					# A phased-out ship's pictures follow its outline's rule (_phased_shown), faint (nothing
					# about another empire's ship beyond what the original shows).
					var ship_now := _ship(index)
					var alpha := 1.0 - k if bool(part.get("out", true)) else k
					if int(ship_now.get("special_status", 0)) == 4:
						alpha *= 0.3 if _phased_shown() else 0.0 # its outline's rule (_phased_shown)
					if tex != null and alpha > 0.0:
						_marks.draw_set_transform(part.at, e.angle, e.sprite.scale)
						_marks.draw_texture(tex, e.sprite.offset + Vector2(e.get("pad", 0.0), e.get("pad", 0.0)), Color(1, 1, 1, alpha))
						_marks.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## The facing a gyro destabilizer's spin shows for a ship (its start facing until the spin begins,
## so the state's final facing doesn't show early), or -1 when no spin holds it.
func _spin_facing(index: int) -> int:
	for effect: Dictionary in _effects:
		if String(effect.kind) != "sfx":
			continue
		for part: Dictionary in effect.parts:
			if String(part.type) != "spin" or int(part.ship) != index:
				continue
			var local := float(effect.t) - float(part.start)
			var steps := int(part.steps)
			var done := 0
			if local > 0.0:
				var slow := float(part.frame_time)
				done = mini(int(local / maxf(slow, 0.001)), 8)
				if done >= 8:
					done = 8 + int((local - 8.0 * slow) / maxf(float(part.fast), 0.001))
				done = mini(done, steps)
			return posmod(int(part.facing) + done, 16)
	return -1


## A retreating ship's way into its portal (owner 2026-11-23: the portal opened and the ship just
## vanished): it slides the part's `slide` ahead, speeding up (CMBTDRW1's warp-out), and stays there
## while the next part fades it inside the portal (item 50).
func _ship_slide(index: int) -> Vector2:
	for effect: Dictionary in _effects:
		if String(effect.kind) != "sfx" or float(effect.t) <= 0.0:
			continue
		for part: Dictionary in effect.parts:
			if int(part.get("ship", -999)) != index or not part.has("slide"):
				continue
			var k := clampf((float(effect.t) - float(part.get("start", 0.0))) / maxf(float(part.get("dur", 1.0)), 0.001), 0.0, 1.0)
			return (part.slide as Vector2) * k * k
	return Vector2.ZERO


## A retreating ship's portal plane, [point, way out] in the ship layer's coordinates, or [] (item 54).
func _ship_clip(index: int) -> Array:
	for effect: Dictionary in _effects:
		if String(effect.kind) != "sfx" or float(effect.t) <= 0.0:
			continue
		for part: Dictionary in effect.parts:
			if int(part.get("ship", -999)) == index and part.has("clip_at"):
				return [part.clip_at, part.clip_dir]
	return []


## A teleported ship (item 83): once its picture has formed it stands at its new place, put there
## rather than eased across the field, until the state has it there too (the game moves it after the
## effect), or a few seconds have passed.
func _hold_teleport(index: int, e: Dictionary) -> void:
	var t: Dictionary = _teleports[index]
	var ship := _ship(index)
	var arrived := int(ship.get("x", -1)) == (t.cell as Vector2i).x and int(ship.get("y", -1)) == (t.cell as Vector2i).y
	if _teleport_forming(index):
		return # as it was until the effect starts, then hidden while forming (_ship_effect_look)
	if arrived or Time.get_ticks_msec() > int(t.since) + 10000:
		_teleports.erase(index)
		if arrived:
			e.shown = e.get("goal", t.dest)
		return
	e.shown = t.dest


## A teleport effect for the ship not yet over: not yet started or its new picture still forming.
func _teleport_forming(index: int) -> bool:
	for effect: Dictionary in _effects:
		if String(effect.kind) != "sfx":
			continue
		for part: Dictionary in effect.parts:
			if String(part.type) == "ghost" and int(part.ship) == index and not bool(part.get("out", true)):
				if float(effect.t) - float(part.get("start", 0.0)) < float(part.get("dur", 0.0)):
					return true
	return false


## A ship's look during a fade, retreat, death or collapse (the ship sprite's modulate).
func _ship_effect_look(index: int) -> Color:
	var look := Color.WHITE
	if _gone.has(index):
		return Color(1, 1, 1, 0) # its death has hidden it: never back before the state drops it
	for effect: Dictionary in _effects:
		if String(effect.kind) != "sfx" or float(effect.t) <= 0.0:
			continue
		for part: Dictionary in effect.parts:
			if int(part.get("ship", -999)) != index:
				continue
			var local := float(effect.t) - float(part.get("start", 0.0))
			var k := clampf(local / maxf(float(part.get("dur", 1.0)), 0.001), 0.0, 1.0)
			match String(part.type):
				"ghost": # a teleport: the ship itself is its two pictures until the new one has formed
					if not bool(part.get("out", true)) and local < float(part.get("dur", 0.0)):
						look.a = 0.0
				"fade":
					if bool(part.get("fade_in_after", false)):
						look.a = minf(look.a, k)
					else:
						look.a = minf(look.a, 1.0 - k)
				"hide":
					if local >= 0.0:
						look.a = 0.0
						_gone[index] = true
				"collapse": # drawn by the effect itself
					look.a = 0.0
					_gone[index] = true
	return look


## Draw_Cloak's darkness and noise frame for a ship's cloak effect: [darkness, frame, kind], or [].
## Kind 1 on: step / 4 up to 6 (24 steps); 2 off: 6 - step / 4; 4 phase out: step / 3 up to 20
## (60 steps); 5 phase in: 12 - step / 3 (36 steps). 55 ms a step.
func _cloak_darkness(index: int) -> Array:
	for effect: Dictionary in _effects:
		if String(effect.kind) != "sfx" or float(effect.t) <= 0.0:
			continue
		for part: Dictionary in effect.parts:
			if String(part.type) != "cloak" or int(part.get("ship", -999)) != index:
				continue
			var step := int((float(effect.t) - float(part.get("start", 0.0))) / maxf(float(part.get("step", TICK_S)), 0.001))
			var steps := int(part.get("steps", 24))
			step = clampi(step, 0, steps - 1)
			var d := 0.0
			match int(part.get("mode", 1)):
				1:
					d = minf(step / 4, 6)
				2:
					d = maxf(6 - step / 4, 0)
				4:
					d = minf(step / 3, 20)
				5:
					d = maxf(12 - step / 3, 0)
			return [d, step % 16, int(part.get("mode", 1))]
	return []


## The legacy frame counter (ship_frame: one a 55 ms tick).
func _legacy_frame() -> int:
	return int(Time.get_ticks_msec() / 55)


var _shield_glow := {} # ship index -> brightening under a shield hit (fades between frames)


## Do_Spherical_SFX's shake: a ship in the blast's reach drawn -2..+2 px off, a new offset each
## frame, while the blast's front passes it (pulsar and flux: rings by distance in squares; the
## others: within the front's radius by frame).
const BLAST_FRONT := [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
	0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
	0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
	0xd, 0xd, 0x16, 0x2e, 0x3d, 0x3d, 0x56, 0x5f, 0x6b, 0x72, 0x76, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xd,
	0x10, 0x19, 0x1e, 0x23, 0x23, 0x23, 0x23, 0x23, 0x23, 0, 0, 0xb, 0x15, 0x2d, 0x40, 0x41, 0x55, 0x61, 0x6c, 0x73, 0x73, 0, 0, 0, 0]


func _ship_shake(index: int) -> Vector2:
	for effect: Dictionary in _effects:
		if String(effect.kind) != "sfx" or float(effect.t) <= 0.0:
			continue
		for part: Dictionary in effect.parts:
			if String(part.type) != "shake" or int(part.get("source", -1)) == index or not _ships.has(index):
				continue
			var frame := int((float(effect.t) - float(part.start)) / maxf(float(part.frame_time), 0.001))
			if float(effect.t) - float(part.start) >= float(part.dur):
				continue
			var type := int(part.blast)
			var d: Vector2 = (_ships[index].shown as Vector2) - (part.at as Vector2)
			var shaking := false
			if type <= 2:
				var ratio := int(maxf(absf(d.x), absf(d.y)) / 20.0)
				shaking = (frame < 5 and ratio == 1) or (frame > 0 and frame < 7 and ratio == 2) or (frame > 4 and frame < 13 and ratio == 3) or (frame > 8 and ratio == 4)
			if not shaking and type != 0 and type != 1:
				var front := int(BLAST_FRONT[mini(type * 25 + frame, BLAST_FRONT.size() - 1)])
				var dist_sq := d.length_squared()
				var reach := float(front * front) + float(int(_ship(index).get("size", 0)) * 25)
				shaking = dist_sq <= reach and (front < 85 or dist_sq <= float(front * front - 625))
			if shaking:
				var h := hash([index, frame, int(part.source)])
				return Vector2(float(h % 5) - 2.0, float((h / 5) % 5) - 2.0)
	return Vector2.ZERO


## The lasting looks (CMBTDRW1::Draw_Ship): stasis ball, plasma web, black-hole vortex, absorber
## glow; a held tractor (Full_Draw_Combat_Screen).
func _draw_lasting() -> void:
	for ship: Dictionary in _ships_list():
		if not _alive(ship):
			continue
		var index := int(ship.i)
		if not _ships.has(index):
			continue
		var at: Vector2 = _ships[index].shown
		var tractor := int(ship.get("tractor", -1))
		if tractor >= 0 and _alive(_ship(tractor)) and _ships.has(tractor):
			_draw_lasting_strip(SFX, 2, 6, at, _ships[tractor].shown)
		if bool(ship.get("stasis", false)):
			var ball: Array = _stasis_ball(index)
			_draw_lasting_anim(SFX + "!shield", ball[0], 0, at, ball[1])
		elif bool(ship.get("webbed", false)):
			var web: Array = _web_sprite(index)
			_draw_lasting_anim(SFX + "!glass=web", web[0], _anim_frame, at, web[1])
		elif bool(ship.get("black_hole", false)):
			var size := int(ship.get("size", 0))
			var vortex := 46 if size == 0 else (45 if size <= 2 else (44 if size <= 4 else 43))
			var frame := (_anim_frame / 2) % 8 + (8 if int(ship.get("black_hole_flag", 1)) != 1 else 0)
			_draw_lasting_anim(SFX + "!glass=bhg", vortex, frame, at, Vector2.ONE)
		elif bool(ship.get("absorbing", false)):
			var size := int(ship.get("size", 0))
			var glow := 51 if size == 0 else (50 if size <= 2 else (49 if size == 3 else 48))
			_draw_lasting_anim(SFX, glow, (_anim_frame / 2 + index) % 4, at, Vector2.ONE, 0.6)


func _draw_lasting_anim(name: String, entry: int, frame: int, at: Vector2, flip: Vector2, alpha := 1.0) -> void:
	var s: Dictionary = art.sprite(name, entry)
	if s.is_empty():
		return
	var box: Vector2 = s.size
	_marks.draw_set_transform(at, 0.0, flip)
	art.draw(_marks, name, entry, frame % s.frames.size(), -box / 2.0, 1.0, Color(1, 1, 1, alpha))
	_marks.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw_lasting_strip(name: String, entry: int, frame: int, a: Vector2, b: Vector2) -> void:
	var s: Dictionary = art.sprite(name, entry)
	var length := a.distance_to(b)
	if s.is_empty() or length < 1.0:
		return
	var box: Vector2 = s.size
	_marks.draw_set_transform((a + b) / 2.0, (b - a).angle(), Vector2(length / box.x, 1.0))
	art.draw(_marks, name, entry, mini(frame, s.frames.size() - 1), -box / 2.0, 1.0)
	_marks.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


# ---- Effects (WP3.9c) ----

## Beam colours by weapon family (legacy builds them per weapon in the palette's beam slots).
const BEAM_COLORS := [["laser", Color(1.0, 0.25, 0.2)], ["fusion", Color(1.0, 0.55, 0.15)], ["phasor", Color(0.6, 0.8, 1.0)],
	["graviton", Color(0.75, 0.45, 1.0)], ["disrupt", Color(0.3, 1.0, 0.85)], ["death", Color(1.0, 0.3, 0.85)],
	["plasma", Color(0.4, 1.0, 0.4)], ["neutron", Color(0.4, 0.9, 1.0)], ["ion", Color(0.55, 0.75, 1.0)],
	["particle", Color(1.0, 0.95, 0.6)], ["tachyon", Color(0.9, 0.9, 1.0)], ["mauler", Color(1.0, 0.75, 0.2)],
	["stellar", Color(1.0, 1.0, 1.0)], ["pulsar", Color(0.9, 0.6, 1.0)], ["spatial", Color(0.7, 0.5, 1.0)],
	["mass driver", Color(0.75, 0.78, 0.82)], ["gauss", Color(0.75, 0.85, 0.95)]]
const PROJECTILE_WORDS := ["mass driver", "gauss", "mauler", "plasma torpedo"]
const SHOT_GAP := 0.06 # seconds between the shots of one weapon
const SHOT_LIFE := 0.28


func _beam_color(name: String) -> Color:
	var lower := name.to_lower()
	for pair in BEAM_COLORS:
		if lower.contains(pair[0]):
			return pair[1]
	return AMBER


## A volley from the engine (combat_native.cpp, Beam). WP3.9 stage 1: the original's own volley,
## tick by tick (beam_volley.gd), drawn natively (beam_draw.gd strands, the game's muzzle flashes
## and hit flares in the weapon's colours). Events without the volley's details (an older engine)
## get the 3.9c drawing: each weapon's shots one after another, sparks where they land.
func play_event(event: Dictionary) -> float:
	if not visible or String(event.get("kind", "")) != "beam":
		return 0.0
	if event.has("attacker"):
		var length := _play_volley(event)
		if length > 0.0:
			return length
		# Not a volley the port draws (a first weapon that isn't a beam): the 3.9c drawing.
	var from := int(event.get("from", -1))
	var to := int(event.get("to", -1))
	var missile := bool(event.get("missile", false))
	var point := Vector2(float(event.get("tx", 0)), float(event.get("ty", 0)))
	var delay := 0.0
	for shot: Dictionary in event.get("shots", []):
		var count := clampi(int(shot.get("count", 1)), 1, 12)
		var name := String(shot.get("name", ""))
		var projectile := false
		for word in PROJECTILE_WORDS:
			if name.to_lower().contains(word):
				projectile = true
		for n in count:
			var jitter := Vector2(randf_range(-6, 6), randf_range(-6, 6))
			_effects.append({"kind": "shot", "t": -delay, "life": SHOT_LIFE + (0.18 if projectile else 0.0), "from": from, "to": to,
				"missile": missile, "point": point, "jitter": jitter, "color": _beam_color(name), "projectile": projectile})
			delay += SHOT_GAP
		delay += 0.05
	return delay + SHOT_LIFE + 0.18 # the last shot has landed


## What changed between two states: ships destroyed (the game's explosion), hull damage (a number
## rising from the ship), shield arcs struck (that arc flashes).
func _diff_effects(before: Dictionary, after: Dictionary) -> void:
	var old_ships: Array = before.get("ships", [])
	for ship: Dictionary in after.get("ships", []):
		var index := int(ship.i)
		if index >= old_ships.size():
			continue
		var old: Dictionary = old_ships[index]
		if int(old.get("status", 1)) != 0:
			continue
		var at: Vector2 = _ships[index].shown if _ships.has(index) else _center(old)
		if int(ship.get("status", 0)) != 0:
			# A death without its event (an older engine): the ordinary explosion.
			# Not a ship that left (owner 2026-11-23: retreating ships exploded as they warped out).
			if int(ship.get("status", 0)) == 5 and not _death_played.has(index) and not bool(ship.get("retreating", false)) \
					and not bool(old.get("retreating", false)):
				_death_played[index] = true
				_play_explosion(index, at, int(old.get("size", 0)))
			continue
		var hp_old := float((old.get("armor", {}) as Dictionary).get("now", 0)) + float((old.get("structure", {}) as Dictionary).get("now", 0))
		var hp_new := float((ship.get("armor", {}) as Dictionary).get("now", 0)) + float((ship.get("structure", {}) as Dictionary).get("now", 0))
		if hp_new < hp_old and not _captures_seen:
			_effects.append({"kind": "damage", "t": 0.0, "life": 1.3, "ship": index, "at": at, "text": "-%d" % int(hp_old - hp_new)})
		var arcs_old: Array = (old.get("shield", {}) as Dictionary).get("arcs", [])
		var arcs_new: Array = (ship.get("shield", {}) as Dictionary).get("arcs", [])
		for a in mini(arcs_old.size(), arcs_new.size()):
			if float(arcs_new[a]) < float(arcs_old[a]) and not _captures_seen and not _native_volleys:
				_effects.append({"kind": "shield", "t": 0.0, "life": 0.45, "ship": index, "arc": a})


func _effect_point(ship_index: int, fallback: Vector2) -> Vector2:
	if _ships.has(ship_index):
		return _ships[ship_index].shown
	return fallback


func _draw_effects(width: float) -> void:
	var font := get_theme_default_font()
	var holding := _cam_hold > 0.0 or _art_hold > 0.0
	for effect: Dictionary in _effects:
		var t: float = effect.t
		if t < 0.0 or (holding and t <= 0.0):
			continue # an effect waiting for the camera (or its art) isn't shown yet
		var life: float = effect.life
		var k := clampf(t / life, 0.0, 1.0)
		match String(effect.kind):
			"sfx":
				_draw_sfx(effect)
			"volley":
				_draw_volley_sprites(effect)
			"shot":
				var from := _effect_point(int(effect.from), effect.get("from_point", Vector2.ZERO))
				var to: Vector2 = effect.point if effect.missile else _effect_point(int(effect.to), Vector2.ZERO)
				to += effect.jitter
				var color: Color = effect.color
				if effect.projectile:
					# A bolt that flies, then sparks.
					var fly := clampf(t / (life * 0.6), 0.0, 1.0)
					var at := from.lerp(to, fly)
					if fly < 1.0:
						_marks.draw_circle(at, 4.0 * width * 1.5, Color(color, 0.35))
						_marks.draw_circle(at, 2.0 * width * 1.5, color.lightened(0.5))
					else:
						_spark(to, (t - life * 0.6) / (life * 0.4), width)
				else:
					var fade := 1.0 - smoothstep(0.55, 1.0, k)
					_marks.draw_line(from, to, Color(color, 0.28 * fade), 7.0 * width)
					_marks.draw_line(from, to, Color(color.lightened(0.35), 0.95 * fade), 2.2 * width)
					_spark(to, k, width)
			"capture":
				if effect.get("waiting", false):
					continue
				var frame := mini(int(t / CAPTURE_FRAME_TIME), int(effect.frames) - 1)
				art.draw(_marks, "capture", int(effect.entry), frame, effect.at, 1.0)
			"explosion":
				var s: Dictionary = art.sprite("cmbtsfx.lbx", int(effect.entry))
				if not s.is_empty():
					var frame := int(k * float(s.frames.size()))
					var box: Vector2 = s.size
					art.draw(_marks, "cmbtsfx.lbx", int(effect.entry), mini(frame, s.frames.size() - 1), effect.at - box / 2.0, 1.0)
				else:
					_marks.draw_circle(effect.at, 30.0 * k, Color(1.0, 0.6, 0.2, 1.0 - k))
			"damage":
				var at: Vector2 = _effect_point(int(effect.ship), effect.at) + Vector2(0, -_radius(int(effect.ship)) - 10.0 - 26.0 * k)
				_marks.draw_set_transform(at, 0.0, Vector2.ONE / _zoom)
				var text_size := font.get_string_size(String(effect.text), HORIZONTAL_ALIGNMENT_LEFT, -1, 16)
				_marks.draw_string_outline(font, Vector2(-text_size.x / 2.0, 0), String(effect.text), HORIZONTAL_ALIGNMENT_LEFT, -1, 16, 4, Color(0, 0, 0, 1.0 - k))
				_marks.draw_string(font, Vector2(-text_size.x / 2.0, 0), String(effect.text), HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(1.0, 0.45, 0.4, 1.0 - k * k))
				_marks.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
			"shield":
				var index := int(effect.ship)
				if not _ships.has(index):
					continue
				var e: Dictionary = _ships[index]
				# Arc a is clockwise from the nose (0 front, 1 right, 2 rear, 3 left); the nose points
				# along the ship's angle.
				var mid: float = e.angle + float(int(effect.arc)) * PI / 2.0
				var radius := _radius(index) + 5.0
				_marks.draw_arc(e.shown, radius, mid - PI / 4.0 + 0.08, mid + PI / 4.0 - 0.08, 18, Color(0.6, 1.0, 0.8, 0.9 * (1.0 - k)), 4.0 * width)
				_marks.draw_arc(e.shown, radius + 3.0 * width, mid - PI / 4.0 + 0.08, mid + PI / 4.0 - 0.08, 18, Color(0.35, 0.95, 0.6, 0.35 * (1.0 - k)), 9.0 * width)


## The game's hull-hit sparks (BEAMS 65) where a shot lands, or a flash until they load.
func _spark(at: Vector2, k: float, width: float) -> void:
	if k < 0.0 or k > 1.0:
		return
	var s: Dictionary = art.sprite("beams.lbx", 65)
	if not s.is_empty():
		var frame := mini(int(k * float(s.frames.size())), s.frames.size() - 1)
		var box: Vector2 = s.size
		art.draw(_marks, "beams.lbx", 65, frame, at - box / 2.0, 1.0, Color(1, 1, 1, 1.0 - k * 0.5))
	else:
		_marks.draw_circle(at, (3.0 + 6.0 * k) * width * 1.5, Color(1.0, 0.85, 0.6, 1.0 - k))

# ---- Native beams (WP3.9 stage 1) ----

## Plans the volley and adds it as an effect; returns its length in seconds.
func _play_volley(event: Dictionary) -> float:
	var entries: Array = []
	for shot: Dictionary in event.get("shots", []):
		entries.append({"weapon": int(shot.get("weapon", 0)), "count": int(shot.get("count", 1)), "result": int(shot.get("flags", 0)),
			"special": int(shot.get("special", 0)), "hits": int(shot.get("hits", 0)), "specials": int(shot.get("specials", 0)),
			"type": int(shot.get("type", 0)), "damage_entry": bool(shot.get("damage_entry", false)),
			"fire_points": shot.get("fire_points", [[0, 0]])})
	var volley := {"entries": entries, "attacker": event.attacker, "target": event.target, "missile": bool(event.get("missile", false)),
		"speedx2": bool(event.get("speedx2", false)), "shield_frames": int(event.get("shield_frames", 10))}
	var planner := BeamVolley.new()
	var ticks: Array = planner.plan(volley)
	if ticks.is_empty():
		return 0.0
	var fragments: Array = []
	for f: Array in event.get("fragments", []):
		fragments.append(BeamVolley.to_colors(f))
	var target_center: Array = event.target.get("center", [0, 0])
	var effect := {"kind": "volley", "t": 0.0, "life": float(ticks.size()) * BeamVolley.TICK, "ticks": ticks, "fragments": fragments,
		"tick": -1, "strands": [], "at": Vector2(float(target_center[0]), float(target_center[1])), "target_size": int(event.target.get("size", 0)), "target_shield": int(event.target.get("shield_size", -1))}
	_native_volleys = true # the original's shield hits now: no 3.9c arc flashes
	effect["speedx2"] = bool(event.get("speedx2", false))
	var afters: Array = []
	for shot: Dictionary in event.get("shots", []):
		afters.append(shot.get("after", {}))
	effect["afters"] = afters
	effect["target_ship"] = int(event.target.get("ship", -1))
	_effects.append(effect)
	if event.has("before") and int(effect.target_ship) >= 0:
		_set_hp_view(int(effect.target_ship), effect, event.before)
	_request_volley_art(effect)
	return float(ticks.size()) * BeamVolley.TICK


## Asks for the volley's flashes and flares in their colours now; the volley waits (at most
## ART_WAIT_MAX) until they are here: each is a new export the first time a weapon fires in a
## direction, and a flash missing on its tick is lost (measured: 6 of 19 late locally).
func _request_volley_art(effect: Dictionary) -> void:
	var wanted := {}
	for ops: Array in effect.ticks:
		for op: Dictionary in ops:
			var slot := int(op.get("slot", 0))
			match String(op.op):
				"burst":
					wanted[[_slot_sprite(_first_ramp(effect, slot), slot), 1 + int(op.variant) * 32 + slot * 16 + int(op.dir)]] = true
				"explosion":
					wanted[[_slot_sprite(_first_ramp(effect, slot), slot), 65 + slot]] = true
				"ball":
					wanted[[_slot_sprite(_first_ramp(effect, 0), 0), 88]] = true
				"shield":
					wanted[[SHIELD_ART, _shield_entry(op, int(op.get("size", effect.get("target_size", 0))), -1 if op.has("size") else int(effect.get("target_shield", -1)))]] = true
	_art_wait = []
	for key: Array in wanted.keys():
		if art.sprite(String(key[0]), int(key[1])).is_empty():
			_art_wait.append(key)
	_art_hold = 0.0001 if not _art_wait.is_empty() else 0.0


## The 16 colours a segment op draws with (Color, 8-bit) and the palette slot's base index.
func _volley_ramp(op: Dictionary, fragments: Array) -> Array:
	if op.has("recipe"):
		var fx: Dictionary = op.recipe
		if not fx.has("_colors"):
			fx["_colors"] = BeamVolley.to_colors(BeamVolley.recipe_ramp(fx))
		return fx._colors
	var frag := int((op.params as Dictionary).get("frag", 0))
	if frag < fragments.size():
		return fragments[frag]
	if not _warned_fragments:
		_warned_fragments = true
		push_warning("combat: a non-recipe beam (fragment %d) without the game's palette fragments; drawn grey" % frag)
	var grey := []
	for i in 16:
		grey.append(Color(i / 15.0, i / 15.0, i / 15.0))
	return grey


## The strands of one tick's segment ops, generated once per tick: [{beam: BeamDraw, ramp, base}].
func _volley_strands(effect: Dictionary, ops: Array) -> Array:
	var out: Array = []
	for op: Dictionary in ops:
		if String(op.op) != "seg":
			continue
		var base := 144 + 16 * int(op.slot)
		var beam: BeamDraw = BeamVolley.strands(op)
		out.append({"beam": beam, "ramp": _volley_ramp(op, effect.fragments), "base": base})
	return out


## A weapon's hit landing: the target's bars drop to what the engine recorded after it.
func _volley_damage(effect: Dictionary, ops: Array) -> void:
	var afters: Array = effect.get("afters", [])
	for op: Dictionary in ops:
		if String(op.op) == "damage":
			var entry := int(op.entry)
			if entry < afters.size() and not (afters[entry] as Dictionary).is_empty() and int(effect.get("target_ship", -1)) >= 0:
				_set_hp_view(int(effect.target_ship), effect, afters[entry])


## A tick's sounds, played by the game (its sound effects and volume; native::Play_Game_Sound).
func _volley_sounds(ops: Array) -> void:
	if art == null or art.game == null:
		return
	for op: Dictionary in ops:
		match String(op.op):
			"sound":
				art.game.play_game_sound(int(op.id), int(op.get("tag", -1)), int(op.get("pitch", 0)))
			"fade":
				art.game.fade_game_sound(int(op.tag), 10)


## The art name of a BEAMS.LBX sprite in the colours of the slot's weapon (sprites.cpp "~").
func _slot_sprite(op_ramp: Array, slot: int) -> String:
	var hex := PackedStringArray()
	for c: Color in op_ramp:
		hex.append(c.to_html(false))
	return "beams.lbx~%d=%s" % [144 + 16 * slot, ".".join(hex)]


func _draw_beams() -> void:
	var holding := _art_hold > 0.0 or _cam_hold > 0.0
	for effect: Dictionary in _effects:
		if String(effect.kind) != "volley" or effect.t < 0.0 or (holding and effect.t <= 0.0):
			continue # a new volley waits for its art or the camera
		var ticks: Array = effect.ticks
		var tick := mini(int(effect.t / BeamVolley.TICK), ticks.size() - 1)
		if tick != int(effect.tick):
			# Each tick passed plays its sounds once (a slow frame may pass several).
			for k in range(int(effect.tick) + 1, tick + 1):
				_volley_sounds(ticks[k])
				_volley_damage(effect, ticks[k])
			effect.tick = tick
			effect.strands = _volley_strands(effect, ticks[tick])
		for st: Dictionary in effect.strands:
			(st.beam as BeamDraw).draw(_beams, st.ramp, int(st.base))


## A volley's muzzle flashes, hit flares and the Mauler's ball on this tick (over the strands).
func _draw_volley_sprites(effect: Dictionary) -> void:
	if (_art_hold > 0.0 or _cam_hold > 0.0) and float(effect.t) <= 0.0:
		return # a new volley waits for its art or the camera
	var ticks: Array = effect.ticks
	var tick := mini(int(effect.t / BeamVolley.TICK), ticks.size() - 1)
	var ops: Array = ticks[tick]
	# Each slot's colours: those of the segment drawn in it this tick, else the last known.
	var ramps: Dictionary = effect.get("slot_ramps", {})
	for op: Dictionary in ops:
		if String(op.op) == "seg":
			ramps[int(op.slot)] = _volley_ramp(op, effect.fragments)
	effect["slot_ramps"] = ramps
	for op: Dictionary in ops:
		var slot := int(op.get("slot", 0))
		match String(op.op):
			"burst":
				if not ramps.has(slot):
					ramps[slot] = _first_ramp(effect, slot)
				var entry := 1 + int(op.variant) * 32 + slot * 16 + int(op.dir)
				_draw_centered(_slot_sprite(ramps[slot], slot), entry, int(op.frame) % 3, op.at)
			"explosion":
				if not ramps.has(slot):
					ramps[slot] = _first_ramp(effect, slot)
				var name := _slot_sprite(ramps[slot], slot)
				var s: Dictionary = art.sprite(name, 65 + slot)
				_note_art(name, 65 + slot, s)
				if not s.is_empty():
					var count: int = s.frames.size()
					var frame := int(op.frame) % maxi(count - 1, 1)
					art.draw(_marks, name, 65 + slot, frame, Vector2(op.at) - Vector2(8, 8), 1.0)
			"ball":
				if not ramps.has(0):
					ramps[0] = _first_ramp(effect, 0)
				_draw_centered(_slot_sprite(ramps[0], 0), 88, 0, op.at)
			"shield":
				_draw_shield_hit(op, effect)
				if int(effect.get("target_ship", -1)) >= 0 and not op.get("reflected", false):
					_shield_glow[int(effect.target_ship)] = 1.0 # Mask_Brighten_Bitmap while it shows


## The colours of the first segment in `slot` anywhere in the volley (a burst on frame 0 comes
## before its weapon's first segment).
func _first_ramp(effect: Dictionary, slot: int) -> Array:
	for ops: Array in effect.ticks:
		for op: Dictionary in ops:
			if String(op.op) == "seg" and int(op.slot) == slot:
				return _volley_ramp(op, effect.fragments)
	return _volley_ramp({"params": {"frag": 0}}, effect.fragments)


## BEAMS::Shield_Anims: the shield hit's entry for its size, direction, special and heavy.
func _shield_entry(op: Dictionary, target_size: int, shield_idx := -1) -> int:
	var size_idx := shield_idx if shield_idx >= 0 else BeamVolley.shield_size(target_size)
	var base_rot: int = SHIELD_BASE_ROT[int(op.rotation) & 15]
	if size_idx >= 4:
		return 113 + size_idx * 5 + base_rot
	if int(op.get("heavy", 0)) != 0:
		return 129 + size_idx
	if int(op.get("special", 0)) != 0:
		return 109 + size_idx * 5 + base_rot
	return 67 + size_idx * 5 + base_rot


## BEAMS::Draw_Shield_Hit: the frame in a box the shield's diameter wide round the target's
## centre, mirrored for the other directions, drawn as glass (the export's tint and strength,
## blended over the ship). Not yet: the ship brightened under it (Mask_Brighten_Bitmap).
func _draw_shield_hit(op: Dictionary, effect: Dictionary) -> void:
	var target_size := int(op.get("size", effect.get("target_size", 0))) # a reflected beam's: the attacker's
	# The target's own shield size (a planet's by its size) unless the hit is on the attacker.
	var shield_idx := -1 if op.has("size") else int(effect.get("target_shield", -1))
	var entry := _shield_entry(op, target_size, shield_idx)
	var s: Dictionary = art.sprite(SHIELD_ART, entry)
	_note_art(SHIELD_ART, entry, s)
	if s.is_empty():
		return
	var diam: float = BeamVolley.SHIELD_DIAMETERS[shield_idx if shield_idx >= 0 else BeamVolley.shield_size(target_size)]
	var method: int = SHIELD_ROT_METHOD[int(op.rotation) & 15]
	var flip := Vector2(-1.0 if method == 1 or method == 2 else 1.0, -1.0 if method == 2 or method == 3 else 1.0)
	var frame := int(op.frame) % maxi(s.frames.size(), 1)
	_marks.draw_set_transform(op.get("at", effect.at), 0.0, flip)
	art.draw(_marks, SHIELD_ART, entry, frame, Vector2(-diam / 2.0, -diam / 2.0), 1.0)
	_marks.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Whether a volley's art was there the first time a tick drew it (measured, WP3.9: the owner plays
## from a network share).
func _note_art(name: String, entry: int, s: Dictionary) -> void:
	var key := "%s/%d" % [name.get_slice("~", 0), entry]
	if art_drawn.has(key):
		return
	if s.is_empty():
		art_late[key] = true
	else:
		art_drawn[key] = true


## ERIC::Draw_Centered: the frame's 1x box centred on `at`.
func _draw_centered(name: String, entry: int, frame: int, at: Vector2i) -> void:
	var s: Dictionary = art.sprite(name, entry)
	_note_art(name, entry, s)
	if s.is_empty():
		return
	var box: Vector2 = s.size
	art.draw(_marks, name, entry, mini(frame, s.frames.size() - 1), Vector2(at) - Vector2(floorf(box.x / 2.0), floorf(box.y / 2.0)), 1.0)


# ---- Settings ----

func _load_setting(key: String, fallback: Variant) -> Variant:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS) != OK:
		return fallback
	return cfg.get_value("combat", key, fallback)


func _save_setting(key: String, value: Variant) -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS)
	cfg.set_value("combat", key, value)
	cfg.save(SETTINGS)


# ---- Layouts (owner 2026-11-24: the design pass's A Bridge and C Command Console beside B Clear Field) ----
# One battle, three arrangements of the same widgets and facts, picked in Options (saved as
# [combat] layout). Clear Field is the default; the others move the pockets and add their panels.

const LAYOUT_NAMES := {"clear": "Clear Field", "bridge": "Bridge", "console": "Command Console"}
var _battle_layout := "clear"
var _layout_pick: OptionButton
var _bridge_card: PanelContainer
var _bridge_name: Label
var _bridge_sub: Label
var _bridge_picture: TextureRect
var _bridge_arcs: Control
var _bridge_bars: Control
var _bridge_values: Label
var _bridge_scroll: ScrollContainer
var _bridge_weapons: VBoxContainer
var _bridge_systems: Label
var _bridge_ship := -1 # the ship the card shows
var _minimap: PanelContainer
var _minimap_draw: Control
var _minimap_drag := false


func _bridge() -> bool:
	return _battle_layout == "bridge"


func _set_battle_layout(name: String) -> void:
	if not LAYOUT_NAMES.has(name):
		name = "clear"
	_battle_layout = name
	_save_setting("layout", name)
	if _layout_pick != null:
		_layout_pick.select(LAYOUT_NAMES.keys().find(name))
	_apply_battle_layout()


func _apply_battle_layout() -> void:
	if _strip == null:
		return
	var bridge := _bridge()
	var console := _console_mode()
	_strip.visible = not bridge and not console
	_minimap.visible = bridge
	_console.visible = console
	_fleets_panel.visible = console
	_bottom.visible = not console and not bridge
	if not console:
		_log_panel.hide()
	_arrange_actions(_battle_layout)
	var card_home: Control = _console_hover if console else _card
	if _card_box.get_parent() != card_home:
		_card_box.get_parent().remove_child(_card_box)
		card_home.add_child(_card_box)
		_card_box.visible = not console or _card_held >= 0
		_card.hide()
		_card.set_meta("ship", -1)

	if not bridge:
		_bridge_card.hide()
	if not state.is_empty():
		_refresh_hud()
	_layout()
	if not state.is_empty() and is_visible_in_tree():
		_fit_fleets() # framed again for the room the layout leaves
		_place_world()


## A: the acting ship's card on the left (picture with its shield arcs, hull, weapons, systems), a
## minimap of the field under it; the target card on the right; the buttons in the bottom right.
func _build_bridge() -> void:
	_bridge_card = _panel(&"Pocket")
	_bridge_card.hide()
	add_child(_bridge_card)
	_bridge_pad = MarginContainer.new()
	_bridge_card.add_child(_bridge_pad)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	v.custom_minimum_size = Vector2(BRIDGE_WIDTH, 0)
	_bridge_pad.add_child(v)
	_bridge_box = v
	_bridge_name = _label("", 0, AMBER)
	_bridge_name.theme_type_variation = &"Heading"
	_bridge_name.clip_text = true
	v.add_child(_bridge_name)
	_bridge_sub = _label("", 12, DIM)
	_bridge_sub.clip_text = true
	v.add_child(_bridge_sub)
	var picture_frame := _panel(&"Row")
	v.add_child(picture_frame)
	_bridge_picture = TextureRect.new()
	_bridge_picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_bridge_picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_bridge_picture.custom_minimum_size = Vector2(BRIDGE_WIDTH - 20, 120)
	picture_frame.add_child(_bridge_picture)
	_bridge_arcs = Control.new()
	_bridge_arcs.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bridge_arcs.set_anchors_preset(Control.PRESET_FULL_RECT)
	_bridge_arcs.draw.connect(func(): _draw_arcs_of(_bridge_arcs, _bridge_ship))
	_bridge_picture.add_child(_bridge_arcs)
	_bridge_bars = _bars_control(Vector2(BRIDGE_WIDTH, 10))
	v.add_child(_bridge_bars)
	_bridge_destruct_slot = VBoxContainer.new() # Self-Destruct, big, under the ship's health (owner 2026-12-17)
	v.add_child(_bridge_destruct_slot)
	_bridge_values = _label("", 12)
	v.add_child(_bridge_values)
	var weapons_head := _label("WEAPONS")
	weapons_head.theme_type_variation = &"Section"
	v.add_child(weapons_head)
	_bridge_scroll = ScrollContainer.new()
	_bridge_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_bridge_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL # the card's fixed height goes to the weapons
	v.add_child(_bridge_scroll)
	_bridge_weapons = VBoxContainer.new()
	_bridge_weapons.add_theme_constant_override("separation", 3)
	_bridge_weapons.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_bridge_scroll.add_child(_bridge_weapons)
	_bridge_systems = _label("", 12, DIM)
	_bridge_systems.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_bridge_systems.custom_minimum_size = Vector2(BRIDGE_WIDTH, 0)
	v.add_child(_bridge_systems)

	_minimap = _panel(&"BottomPocket")
	_minimap.hide()
	add_child(_minimap)
	_minimap_pad = MarginContainer.new()
	_minimap.add_child(_minimap_pad)
	var map_col := VBoxContainer.new()
	map_col.add_theme_constant_override("separation", 8)
	_minimap_pad.add_child(map_col)
	# The buttons in two rows over the map, in the same pocket (owner 2026-11-24: docked, not floating).
	_bridge_rows = VBoxContainer.new()
	_bridge_rows.add_theme_constant_override("separation", 6)
	map_col.add_child(_bridge_rows)
	_minimap_draw = Control.new()
	_minimap_draw.custom_minimum_size = Vector2(BRIDGE_WIDTH, 170)
	_minimap_draw.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_minimap_draw.tooltip_text = "The whole field: click or drag to look there"
	_minimap_draw.draw.connect(_draw_minimap)
	_minimap_draw.gui_input.connect(_minimap_input)
	map_col.add_child(_minimap_draw)


const BRIDGE_WIDTH := 290.0
var _bridge_box: VBoxContainer
var _bridge_rows: VBoxContainer
var _bridge_destruct_slot: VBoxContainer # Bridge: under the ship's bars
var _bridge_pad: MarginContainer
var _minimap_pad: MarginContainer
var _fleets_pad: MarginContainer


## The action buttons in a row (Clear Field), two by two (Bridge) or a column (Command Console).
## Where each layout puts the buttons (owner, 2026-12-17): rows of names, Self-Destruct's own place,
## and Auto's share of its row (2: twice a button's width; the Console's Auto spans both columns).
## Clear Field's button rows at their narrowest: four buttons with "End turn" whole.
const CLEAR_BUTTONS_MIN := 4 * 92.0 + 3 * 6.0
const ACTION_ROWS := {
	"clear": [["board", "auto", "scan", "wait"], ["self_destruct", "retreat", "end_turn", "done"]],
	"bridge": [["board", "auto", "scan"], ["retreat", "end_turn", "done", "wait"]],
	"console": [["auto"], ["wait", "scan"], ["done", "board"], ["end_turn", "retreat"]],
}
var _arranged := ""


func _action_button(name: String) -> Button:
	match name:
		"auto": return _auto_button
		"wait": return _wait_button
		"done": return _done_button
		"end_turn": return _end_button
	return _order_buttons[name]


const BUTTON_STATES := ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]


## The theme's button with less padding at its sides: the Bridge's and Console's narrow buttons
## clipped "End turn" and "Retreat" inside the frame's own padding.
func _tight_button(b: Button) -> void:
	for state: String in BUTTON_STATES:
		var box := b.get_theme_stylebox(state)
		if box == null:
			continue
		var copy: StyleBox = box.duplicate()
		# A theme's scripted stylebox (Chrome's metal.gd) keeps its art in script variables, which
		# duplicate() leaves at their defaults: copied by hand (the frames drew empty).
		for prop: Dictionary in box.get_property_list():
			if int(prop.usage) & PROPERTY_USAGE_SCRIPT_VARIABLE:
				copy.set(prop.name, box.get(prop.name))
		box = copy
		box.content_margin_left = minf(box.get_content_margin(SIDE_LEFT), 4.0)
		box.content_margin_right = minf(box.get_content_margin(SIDE_RIGHT), 4.0)
		b.add_theme_stylebox_override(state, box)


func _arrange_actions(layout: String) -> void:
	if _arranged == layout:
		return
	_arranged = layout
	var home: VBoxContainer = {"clear": _actions_rows, "bridge": _bridge_rows, "console": _console_buttons}[layout]
	var buttons: Array = [_auto_button, _wait_button, _done_button, _end_button] + _order_list()
	for b: Button in buttons:
		b.get_parent().remove_child(b)
		b.remove_theme_font_size_override("font_size")
		b.custom_minimum_size = Vector2.ZERO
		b.clip_text = false
		b.size_flags_stretch_ratio = 1.0
		b.size_flags_horizontal = Control.SIZE_FILL
		b.size_flags_vertical = Control.SIZE_FILL
		for state in BUTTON_STATES:
			b.remove_theme_stylebox_override(state)
	var rows: Array = ACTION_ROWS[layout]
	# One HBox per row in the layout's box (Clear Field keeps its two, _actions and _orders_row).
	while home.get_child_count() < rows.size():
		var r := HBoxContainer.new()
		r.add_theme_constant_override("separation", 6 if layout != "console" else 4)
		home.add_child(r)
	for i in home.get_child_count():
		var row: HBoxContainer = home.get_child(i)
		row.visible = i < rows.size()
		row.size_flags_vertical = Control.SIZE_EXPAND_FILL if layout == "console" else Control.SIZE_FILL
		if i >= rows.size():
			continue
		for name: String in rows[i]:
			var b := _action_button(name)
			row.add_child(b)
			match layout:
				"clear": # one width each, the rows as wide as the ship's pocket under them (_layout)
					b.clip_text = true
					b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
					_tight_button(b)
				"bridge": # the map's width (owner: the frame lined up with the card's again)
					b.clip_text = true
					b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
					b.size_flags_stretch_ratio = 2.0 if name == "auto" else 1.0
					b.add_theme_font_size_override("font_size", 13)
					_tight_button(b)
				"console":
					b.clip_text = true
					b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
					b.size_flags_vertical = Control.SIZE_EXPAND_FILL
					b.add_theme_font_size_override("font_size", 12)
					_tight_button(b)
	var destruct: Button = _order_buttons.self_destruct
	if destruct.get_parent() == null:
		# Bridge and Console: a big Self-Destruct under the ship's shield and health.
		(_bridge_destruct_slot if layout == "bridge" else _destruct_slot).add_child(destruct)
		destruct.custom_minimum_size = Vector2(0, 26)
	destruct.text = _destruct_text()
	_destruct_armed = false
	_actions_rows.visible = layout == "clear"


## Self-Destruct's label: "Destruct" in Clear Field's rows, where the whole name was cut off (owner,
## 2026-12-17); the big button elsewhere has room for it.
func _destruct_text() -> String:
	return "Destruct" if _arranged == "clear" else String(ORDER_TEXT.self_destruct)


## The left column's inner width (the card's contents and the minimap).
func _bridge_set_width(w: float) -> void:
	w = roundf(w)
	if is_equal_approx(_bridge_box.custom_minimum_size.x, w):
		return
	_bridge_box.custom_minimum_size.x = w
	_bridge_picture.custom_minimum_size.x = w - 20.0
	_bridge_bars.custom_minimum_size.x = w
	_bridge_systems.custom_minimum_size.x = w
	_minimap_draw.custom_minimum_size.x = w
	_bridge_card.reset_size()
	_minimap.reset_size()


## The shield's four arcs written round a ship's picture (the scan panel's and the bridge card's).
func _draw_arcs_of(item: Control, index: int) -> void:
	var ship := _ship(index)
	var shield: Dictionary = ship.get("shield", {})
	if int(shield.get("max", 0)) <= 0:
		return
	var arcs: Array = shield.get("arcs", [0, 0, 0, 0])
	var font := get_theme_default_font()
	var size_px := 13
	var c := item.size / 2.0
	var places := [Vector2(item.size.x - 4.0, c.y), Vector2(c.x, item.size.y - 2.0), Vector2(4.0, c.y), Vector2(c.x, 14.0)]
	for a in 4:
		var text := str(int(arcs[a]))
		var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px).x
		var at: Vector2 = places[a]
		var pos := Vector2(at.x - w / 2.0, at.y)
		if a == 0:
			pos.x = at.x - w
		elif a == 2:
			pos.x = at.x
		item.draw_string_outline(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px, 4, Color(0, 0, 0, 0.9))
		item.draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px, Color(0.6, 1.0, 0.8))


## The acting ship's card (Bridge): shown while one of the player's ships acts.
func _refresh_bridge() -> void:
	if _bridge_card == null:
		return
	var acting := _ship(int(state.get("ship", -1)))
	if not _bridge() or not _alive(acting) or not _mine(acting):
		_bridge_card.hide()
		return
	var index := int(state.get("ship", -1))
	_bridge_ship = index
	_bridge_card.show()
	var scan: Dictionary = acting.get("scan", {})
	_bridge_name.text = String(acting.get("name", ""))
	var sub := []
	for key in ["hull", "crew", "officer"]:
		if scan.has(key) and String(scan[key]) != "":
			sub.append(String(scan[key]))
	_bridge_sub.text = "   ·   ".join(sub)
	var sprite_info: Dictionary = acting.get("sprite", {})
	_bridge_picture.texture = art.texture(String(sprite_info.get("lbx", "")), int(sprite_info.get("entry", -1)), 0)
	Globe.dress(_bridge_picture, String(sprite_info.get("lbx", "")), int(sprite_info.get("entry", -1)))
	_bridge_arcs.queue_redraw()
	_set_bars(_bridge_bars, _view_ship(acting))
	var armor: Dictionary = acting.get("armor", {})
	var structure: Dictionary = acting.get("structure", {})
	_bridge_values.text = "Armour %d / %d    Structure %d / %d\n%d moves%s" % [int(armor.get("now", 0)), int(armor.get("max", 0)),
		int(structure.get("now", 0)), int(structure.get("max", 0)), int(acting.get("moves", 0)),
		("    ·    marines %d" % int(acting.get("marines", 0))) if int(acting.get("marines", 0)) > 0 else ""]
	for child in _bridge_weapons.get_children():
		_bridge_weapons.remove_child(child)
		child.queue_free()
	var in_arc := _hover_reach()
	var targeted := _hover_targeted()
	for weapon: Dictionary in acting.get("weapons", []):
		var slot := int(weapon.get("slot", 0))
		var count := int(weapon.get("count", 0))
		var lit := targeted and in_arc.has(slot)
		var info := _weapon_status(weapon, targeted, lit)
		var row := _panel(&"RowOpen" if lit else &"Row")
		row.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		row.tooltip_text = "Click: ready, held (skips the next volley), off"
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 6)
		row.add_child(line)
		var glyph := preload("arc_glyph.gd").new()
		glyph.arc = _arc_glyph_index(int(weapon.get("arc", 0)))
		glyph.custom_minimum_size = Vector2(20, 20)
		glyph.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		line.add_child(glyph)
		line.add_child(_weapon_name_row(weapon, count, 12, SYSTEMS_COLOR if count == 0 else TEXT))
		row.tooltip_text = _weapon_tip(weapon) + "\n\nClick: ready, held (skips the next volley), off"
		line.add_child(_label(String(info[0]), 11, FIRE if lit else (SYSTEMS_COLOR if count == 0 else DIM)))
		if bool(info[1]):
			row.modulate = Color(1, 1, 1, 0.5)
		row.gui_input.connect(func(event: InputEvent):
			var b := event as InputEventMouseButton
			if b != null and b.button_index == MOUSE_BUTTON_LEFT and not b.pressed and count > 0:
				_act({"action": "toggle_weapon", "slot": slot})
			if b != null and b.button_index == MOUSE_BUTTON_LEFT:
				accept_event())
		_bridge_weapons.add_child(row)
	var sys := []
	for key: Array in [["computer", "Computer"], ["drive", "Drive"], ["shield", "Shield"]]:
		if scan.has(key[0]) and String(scan[key[0]]) != "":
			sys.append("%s: %s" % [key[1], String(scan[key[0]])])
	var specials: Array = (scan.get("specials", []) as Array).map(func(s: Dictionary) -> String:
		return String(s.get("name", "")) + (" (damaged)" if bool(s.get("damaged", false)) else ""))
	if not specials.is_empty():
		sys.append(", ".join(specials))
	_bridge_systems.text = "\n".join(sys)


## A weapon's status line and whether it reads dim (the strip's chips and the bridge card's rows).
func _weapon_status(weapon: Dictionary, targeted: bool, lit: bool) -> Array:
	var count := int(weapon.get("count", 0))
	# The game's setting (combat1.cpp TOGGLE_WEAPON): 1 ready, 0 held out of the next volley (it
	# comes back on after that volley), -1 off. "Fired" only for a weapon spent this turn (owner
	# 2026-11-24: a held weapon read "fired").
	var active := int(weapon.get("active", 1))
	var spent := bool(weapon.get("spent", false))
	var kind := String(weapon.get("spent_kind", ""))
	var status := ""
	if count == 0:
		status = "destroyed"
	elif spent and kind == "empty":
		status = "empty"
	elif spent and kind == "recharging":
		status = "reload %d" % int(weapon.get("ammo", 0)) # a torpedo's ammo counts the turns
	elif spent:
		status = "fired"
	elif active == -1:
		status = "off"
	elif active == 0:
		status = "held"
	elif targeted:
		status = "can hit" if lit else _miss_reason(int(weapon.get("slot", -1)))
	elif bool(weapon.get("charged", false)) and int(weapon.get("shots_left", 0)) > 0:
		status = "ready ×2" # charged: a second volley after this one
	else:
		status = "ready"
	return [status, count == 0 or active != 1 or spent or (targeted and not lit)]


## Why a ready weapon can't hit the hovered enemy (the state's per-target lists).
func _miss_reason(slot: int) -> String:
	if _hover_reach("wrong_target").has(slot):
		return _short_reason(String(_hover_why().get(slot, "")))
	if _hover_reach("out_of_arc").has(slot):
		return "out of arc"
	if _hover_reach("out_of_range").has(slot):
		return "too far"
	return "can't hit"


## A target-kind reason (the state's "why") as the rows' short status: the target in stasis, the
## weapon would do nothing to it, or it may not aim at it at all.
func _short_reason(why: String) -> String:
	if why == "target in stasis":
		return "in stasis"
	if why.begins_with("no effect") or why == "already in a black hole":
		return "no effect"
	return "can't target"


## A weapon's name, with its ammo after it ("Merculite Missile (4 ammo)"; owner 2026-12-04: the
## original list's "x4" read as a count), before any modification tags.
func _weapon_name_text(weapon: Dictionary) -> String:
	var ammo := int(weapon.get("ammo", 0))
	var name := _weapon_title(weapon) # with #44's Heavy/PD prefix
	if ammo > 0 and ammo < 99 and String(weapon.get("spent_kind", "")) != "recharging":
		name += " (%d ammo)" % ammo
	return name


## The minimap (Bridge): the field, every ship in its side's colour, the planet, the camera's view.
func _draw_minimap() -> void:
	var item := _minimap_draw
	var field := _field_size()
	if field.x <= 0.0 or field.y <= 0.0:
		return
	var k := minf(item.size.x / field.x, item.size.y / field.y)
	var at := (item.size - field * k) / 2.0
	item.draw_rect(Rect2(at, field * k), Color(0.02, 0.04, 0.08, 0.9))
	item.draw_rect(Rect2(at, field * k), Color(0.45, 0.55, 0.7, 0.5), false, 1.0)
	var ships := _ships_list()
	for i in ships.size():
		var ship: Dictionary = ships[i]
		if not _alive(ship) or _unseen(i): # item 98: nothing marks an unseen phased ship
			continue
		var p: Vector2 = at + _center(ship) * k
		if bool(ship.get("planet", false)):
			item.draw_circle(p, 6.0, _color(ship).darkened(0.2))
			continue
		var s := 3.0 + float(int(ship.get("size", 1)))
		var c := _color(ship)
		if i == int(state.get("ship", -2)):
			item.draw_rect(Rect2(p - Vector2(s, s) / 2.0 - Vector2(2, 2), Vector2(s, s) + Vector2(4, 4)), AMBER, false, 1.5)
		item.draw_rect(Rect2(p - Vector2(s, s) / 2.0, Vector2(s, s)), c)
	var view := Rect2(_to_world(Vector2.ZERO), size / _zoom)
	item.draw_rect(Rect2(at + view.position * k, view.size * k), AMBER, false, 1.0)


func _minimap_input(event: InputEvent) -> void:
	var b := event as InputEventMouseButton
	var m := event as InputEventMouseMotion
	if b != null and b.button_index == MOUSE_BUTTON_LEFT:
		_minimap_drag = b.pressed
		if b.pressed:
			_minimap_look(b.position)
		_minimap_draw.accept_event()
	elif m != null and _minimap_drag:
		_minimap_look(m.position)
		_minimap_draw.accept_event()


func _minimap_look(at: Vector2) -> void:
	var field := _field_size()
	var k := minf(_minimap_draw.size.x / field.x, _minimap_draw.size.y / field.y)
	var origin := (_minimap_draw.size - field * k) / 2.0
	_cam = (at - origin) / k
	_cam_goal = Vector2.INF
	_place_world()


## Bridge placement, after Clear Field's (`_layout`): the card and minimap down the left, the round
## box in the top right, the buttons in the bottom right.
func _layout_bridge() -> void:
	var edge := _edge()
	_dock_style(_bridge_card, &"Pocket")
	_dock_style(_minimap, &"BottomPocket")
	_pad_from_frame(_bridge_pad, _bridge_card, false, true)
	_pad_from_frame(_minimap_pad, _minimap, false, true)
	# The initiative bar and the Options tab keep their place and size in every layout (owner
	# 2026-11-24: the constant space the layouts build around), so the left column narrows to end
	# short of the bar (at 4:3 half the screen leaves it about 340 px).
	var chrome := _bridge_card.get_combined_minimum_size().x - _bridge_box.custom_minimum_size.x
	var room_x := _timeline.position.x - _grow(_timeline, 0) - 14.0 - edge - _grow(_bridge_card, 2) - chrome
	_bridge_set_width(clampf(room_x, 200.0, BRIDGE_WIDTH))
	# Docked as Clear Field's pockets are (owner 2026-11-24): the buttons and the map in the bottom
	# left corner, the ship's card from the top left corner down to them, a fixed height.
	_minimap.custom_minimum_size.x = _bridge_box.custom_minimum_size.x + chrome
	_minimap.reset_size()
	_minimap.position = Vector2(edge, size.y - edge - _minimap.size.y)
	# The card's lower bar is the map's upper one, joined to the frame with tees (owner 2026-11-24,
	# BridgeMarkup.png); a theme without a frame keeps a gap.
	var card_bottom := _minimap.position.y - _grow(_minimap, 1) - _grow(_bridge_card, 3) + (_shared_bar() if not tee.is_empty() else -8.0)
	_bridge_card.custom_minimum_size.y = maxf(card_bottom - edge, 120.0)
	_bridge_scroll.custom_minimum_size = Vector2(0, 30)
	_bridge_card.reset_size()
	_bridge_card.position = Vector2(edge, edge)
	_top_left.reset_size()
	_top_left.position = Vector2(size.x - edge - _top_left.size.x, edge)
	if _warn_panel.visible:
		var tab_top := _minimap.position.y - _grow(_minimap, 1)
		_warn_panel.position = Vector2(clampf(_minimap.position.x + (_minimap.size.x - _warn_panel.size.x) / 2.0, 0.0, size.x - _warn_panel.size.x),
			lerpf(tab_top + 4.0, tab_top - _warn_panel.size.y - 6.0, clampf(_warn_anim, 0.0, 1.0)))


## How far a docked pocket's contents keep from the screen frame's side bar (the round box's rule).
func _frame_clear(panel: PanelContainer) -> int:
	if tee.is_empty():
		return 0
	var box := panel.get_theme_stylebox("panel")
	var inner := box.get_content_margin(SIDE_LEFT) if box != null else 0.0
	return int(maxf(0.0, 2.0 * float(tee.bar_center) + 12.0 - (_edge() + inner)))


## A docked pocket's padding: clear of the frame on its side, a little on the other.
## `bottom`: the pocket's lower edge lies on a bar (the screen frame's, or a pocket it is joined
## to), so its contents keep clear of that too (owner 2026-11-24: the map ran under the bar).
func _pad_from_frame(pad: MarginContainer, panel: PanelContainer, right: bool, bottom := false) -> void:
	var clear := _frame_clear(panel)
	pad.add_theme_constant_override("margin_left", 4 if right else clear)
	pad.add_theme_constant_override("margin_right", clear if right else 4)
	pad.add_theme_constant_override("margin_bottom", int(ceilf(_shared_bar())) + 2 if bottom and not tee.is_empty() else 0)


## An edge pocket's style, or the theme's Pane where it has none (Glass: no screen frame).
func _dock_style(panel: PanelContainer, wanted: StringName) -> void:
	var variation: StringName = &"Pane" if get_theme_stylebox("panel", wanted) is StyleBoxEmpty else wanted
	if panel.theme_type_variation != variation:
		panel.theme_type_variation = variation


# ---- C Command Console (owner 2026-11-24) ----
# A console along the bottom: the acting ship, its weapons as a table with each one's fire setting
# (On, Once, Off), its systems, the buttons. The Fleets column on the right lists both sides (a click
# looks at the ship); the round box sits top left with a short log of the battle under it.

var _console: PanelContainer
var _console_name: Label
var _console_sub: Label
var _console_picture: TextureRect
var _console_arcs: Control
var _console_bars: Control
var _console_weapons: VBoxContainer
var _console_scroll: ScrollContainer
var _console_head_pad: Control # the header's room over the rows' scroll bar, so the columns line up
var _console_systems: Label
var systems_scroll: ScrollContainer # the systems text's scroll (one console height for every ship)
var _console_buttons: VBoxContainer
var _console_target: MarginContainer
var _console_rule: Control
var _console_rule_thin: VSeparator
var _console_hover: ScrollContainer
var _console_target_hint: Label
var _console_log_box: VBoxContainer
var _console_ship := -1
var _fleets_panel: PanelContainer
var _fleets_scroll: ScrollContainer
var _fleets_box: VBoxContainer
var _fleets_key := ""
var _log_panel: PanelContainer
var _log_text: RichTextLabel
var _log_lines: Array = []
const CONSOLE_HEIGHT := 150.0
## The Command Console's MODS column: room for the tags of a weapon with every modification its kind
## takes (a missile's six: "MV EC HA FS EG OV").
const CONSOLE_ARC_WIDTH := 28.0
const CONSOLE_STATUS_WIDTH := 100.0
const LOG_SHOWN := 6


func _console_mode() -> bool:
	return _battle_layout == "console"


func _build_console() -> void:
	_console = _panel(&"BottomPocket")
	_console.hide()
	add_child(_console)
	var pad := MarginContainer.new() # clear of the frame's edge
	pad.add_theme_constant_override("margin_left", 10)
	pad.add_theme_constant_override("margin_right", 10)
	_console.add_child(pad)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.custom_minimum_size = Vector2(0, CONSOLE_HEIGHT)
	pad.add_child(row)
	# The ship.
	var who := VBoxContainer.new()
	who.add_theme_constant_override("separation", 3)
	who.custom_minimum_size = Vector2(170, 0)
	row.add_child(who)
	_console_name = _label("", 15, AMBER)
	_console_name.clip_text = true
	who.add_child(_console_name)
	_console_sub = _label("", 11, DIM)
	_console_sub.clip_text = true
	who.add_child(_console_sub)
	_console_picture = TextureRect.new()
	_console_picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_console_picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_console_picture.custom_minimum_size = Vector2(170, 78)
	who.add_child(_console_picture)
	_console_arcs = Control.new()
	_console_arcs.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_console_arcs.set_anchors_preset(Control.PRESET_FULL_RECT)
	_console_arcs.draw.connect(func(): _draw_arcs_of(_console_arcs, _console_ship))
	_console_picture.add_child(_console_arcs)
	_console_bars = _bars_control(Vector2(170, 8))
	who.add_child(_console_bars)
	_destruct_slot = VBoxContainer.new()
	who.add_child(_destruct_slot)
	row.add_child(VSeparator.new())
	# The buttons beside the ship and its weapons: every clickable action together (owner
	# 2026-11-24, CommandConsolMarkup.png).
	# Two columns of taller buttons (owner, 2026-12-17: one column left them short and wide).
	_console_buttons = VBoxContainer.new()
	_console_buttons.add_theme_constant_override("separation", 4)
	_console_buttons.custom_minimum_size = Vector2(146, 0)
	row.add_child(_console_buttons)
	row.add_child(VSeparator.new())
	# The weapon table: name (with its modification tags, as select combat shows them), arc, status.
	# A click on a weapon steps its setting, as on the Bridge and the chips.
	var table := VBoxContainer.new()
	table.add_theme_constant_override("separation", 2)
	# At least the width it had with its MODS column (all of it the names' now), and a share of the
	# spare width.
	table.custom_minimum_size.x = 370 # fits a 4:3 screen in Glass too, with the buttons' two columns
	table.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(table)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 6)
	table.add_child(head)
	for col: Array in [["WEAPON", 0.0, HORIZONTAL_ALIGNMENT_LEFT], ["ARC", CONSOLE_ARC_WIDTH, HORIZONTAL_ALIGNMENT_CENTER],
			["STATUS", CONSOLE_STATUS_WIDTH, HORIZONTAL_ALIGNMENT_RIGHT]]:
		var l := _label(String(col[0]), 11, DIM)
		l.horizontal_alignment = col[2]
		if float(col[1]) > 0.0:
			l.custom_minimum_size.x = float(col[1])
		else:
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		head.add_child(l)
	_console_head_pad = Control.new()
	_console_head_pad.visible = false # shown only over a scroll bar: hidden, it adds no gap either
	head.add_child(_console_head_pad)
	_console_scroll = ScrollContainer.new()
	_console_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_console_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	table.add_child(_console_scroll)
	_console_weapons = VBoxContainer.new()
	_console_weapons.add_theme_constant_override("separation", 0) # rows as tight as their text: more weapons in view
	_console_weapons.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_console_scroll.add_child(_console_weapons)
	row.add_child(VSeparator.new())
	# Systems and specials.
	_console_systems = _label("", 11, DIM)
	_console_systems.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# A small share of the spare width: the weapon table and the log take most of it, and at 1280 px
	# the row still fits the window.
	_console_systems.custom_minimum_size = Vector2(82, 0) # with the scroll's bar, the 100 it had
	_console_systems.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_console_systems.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	# In a scroll of the row's height (owner, 2026-12-17: a ship with more specials wrapped to more
	# lines and the console's frame grew; it keeps one height for every ship).
	systems_scroll = ScrollContainer.new()
	systems_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	systems_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	systems_scroll.size_flags_stretch_ratio = 0.5
	systems_scroll.add_child(_console_systems)
	row.add_child(systems_scroll)
	# A thick partition, the screen frame's bar (drawn by _draw_frame), between the ship's side and
	# the battle's: the hover area and the log (owner 2026-11-24).
	_console_rule = Control.new()
	_console_rule.custom_minimum_size = Vector2(12, 0)
	_console_rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_console_rule)
	_console_rule_thin = VSeparator.new() # a theme without a frame
	row.add_child(_console_rule_thin)
	# The hover area: the card of the last ship pointed at.
	_console_hover = ScrollContainer.new()
	_console_hover.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_console_hover.custom_minimum_size = Vector2(250, 0)
	row.add_child(_console_hover)
	row.add_child(VSeparator.new())
	# The combat log (owner 2026-11-24): the whole battle, the newest line kept in view.
	_console_target = MarginContainer.new()
	_console_target.custom_minimum_size = Vector2(230, 0)
	_console_target.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_console_target)
	_console_log_box = VBoxContainer.new()
	_console_log_box.add_theme_constant_override("separation", 4)
	_console_target.add_child(_console_log_box)

	_fleets_panel = _panel(&"Pocket")
	_fleets_panel.hide()
	add_child(_fleets_panel)
	_fleets_pad = MarginContainer.new()
	_fleets_panel.add_child(_fleets_pad)
	var fv := VBoxContainer.new()
	fv.add_theme_constant_override("separation", 6)
	fv.custom_minimum_size = Vector2(230, 0)
	_fleets_pad.add_child(fv)
	var title := _label("FLEETS")
	title.theme_type_variation = &"Section"
	fv.add_child(title)
	_fleets_scroll = ScrollContainer.new()
	_fleets_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_fleets_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	fv.add_child(_fleets_scroll)
	_fleets_box = VBoxContainer.new()
	_fleets_box.add_theme_constant_override("separation", 3)
	_fleets_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_fleets_scroll.add_child(_fleets_box)

	_log_panel = _panel(&"Pane") # unused since the log moved into the console
	_log_panel.hide()
	add_child(_log_panel)
	var lv := _console_log_box
	var log_title := _label("COMBAT LOG")
	log_title.theme_type_variation = &"Section"
	lv.add_child(log_title)
	_log_text = RichTextLabel.new()
	_log_text.bbcode_enabled = true
	_log_text.fit_content = false # a fixed box: the newest line kept in view, the wheel scrolls back
	_log_text.scroll_active = true
	_log_text.scroll_following = true
	_log_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_log_text.mouse_filter = Control.MOUSE_FILTER_PASS
	_log_text.custom_minimum_size = Vector2(220, 0)
	_log_text.add_theme_font_size_override("normal_font_size", 12)
	lv.add_child(_log_text)


## The acting ship in the console (shown while one of the player's ships acts).
func _refresh_console() -> void:
	if _console == null or not _console_mode():
		return
	var index := int(state.get("ship", -1))
	var acting := _ship(index)
	var mine := _alive(acting) and _mine(acting)
	for c in [_console_name, _console_sub, _console_picture, _console_bars, _console_scroll, systems_scroll]:
		(c as CanvasItem).modulate.a = 1.0 if mine else 0.0
	_refresh_fleets()
	if not mine:
		return
	if _console_ship != index:
		systems_scroll.scroll_vertical = 0 # a new ship's text from its top
	_console_ship = index
	var scan: Dictionary = acting.get("scan", {})
	_console_name.text = String(acting.get("name", ""))
	var sub := []
	for key in ["hull", "crew"]:
		if scan.has(key) and String(scan[key]) != "":
			sub.append(String(scan[key]))
	_console_sub.text = "   ·   ".join(sub)
	var sprite_info: Dictionary = acting.get("sprite", {})
	_console_picture.texture = art.texture(String(sprite_info.get("lbx", "")), int(sprite_info.get("entry", -1)), 0)
	Globe.dress(_console_picture, String(sprite_info.get("lbx", "")), int(sprite_info.get("entry", -1)))
	_console_arcs.queue_redraw()
	_set_bars(_console_bars, _view_ship(acting))
	for child in _console_weapons.get_children():
		_console_weapons.remove_child(child)
		child.queue_free()
	var in_arc := _hover_reach()
	var targeted := _hover_targeted()
	for weapon: Dictionary in acting.get("weapons", []):
		var slot := int(weapon.get("slot", 0))
		var count := int(weapon.get("count", 0))
		var lit := targeted and in_arc.has(slot)
		var info := _weapon_status(weapon, targeted, lit)
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 6)
		# A click steps the game's setting: Ready -> Held -> Off (the status shows which); the wheel
		# still scrolls the table (PASS).
		line.mouse_filter = Control.MOUSE_FILTER_PASS
		line.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		line.tooltip_text = _weapon_tip(weapon) + "\n\nClick: ready, held (skips the next volley), off"
		line.gui_input.connect(func(event: InputEvent):
			var b := event as InputEventMouseButton
			if b != null and b.button_index == MOUSE_BUTTON_LEFT and not b.pressed and count > 0:
				_act({"action": "toggle_weapon", "slot": slot})
			if b != null and b.button_index == MOUSE_BUTTON_LEFT:
				line.accept_event())
		# The name with its modification tags after it, as select combat shows them.
		var tags := _weapon_tags(weapon)
		var name := _label("%d × %s" % [count, _weapon_name_text(weapon)] + ((" " + tags) if tags != "" else ""), 13,
				FIRE if lit else (SYSTEMS_COLOR if count == 0 else TEXT))
		name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name.clip_text = true
		name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		line.add_child(name)
		var glyph := preload("arc_glyph.gd").new()
		glyph.arc = _arc_glyph_index(int(weapon.get("arc", 0)))
		glyph.custom_minimum_size = Vector2(CONSOLE_ARC_WIDTH, 20)
		glyph.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		glyph.mouse_filter = Control.MOUSE_FILTER_IGNORE
		line.add_child(glyph)
		var status := _label(String(info[0]), 12, FIRE if lit else DIM)
		status.custom_minimum_size.x = CONSOLE_STATUS_WIDTH
		status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		status.clip_text = true
		line.add_child(status)
		_console_weapons.add_child(line)
	_fit_console_head.call_deferred()
	var lines := []
	var armor: Dictionary = acting.get("armor", {})
	var structure: Dictionary = acting.get("structure", {})
	lines.append("Armour %d / %d   Structure %d / %d" % [int(armor.get("now", 0)), int(armor.get("max", 0)), int(structure.get("now", 0)), int(structure.get("max", 0))])
	lines.append("%d moves%s" % [int(acting.get("moves", 0)), ("   ·   marines %d" % int(acting.get("marines", 0))) if int(acting.get("marines", 0)) > 0 else ""])
	for key: Array in [["computer", "Computer"], ["drive", "Drive"], ["shield", "Shield"]]:
		if scan.has(key[0]) and String(scan[key[0]]) != "":
			lines.append("%s: %s" % [key[1], String(scan[key[0]])])
	var specials: Array = (scan.get("specials", []) as Array).map(func(s: Dictionary) -> String:
		return String(s.get("name", "")) + (" (damaged)" if bool(s.get("damaged", false)) else ""))
	if not specials.is_empty():
		lines.append(", ".join(specials))
	_console_systems.text = "\n".join(lines)


## The header keeps the rows' scroll bar's width at its end while the bar shows, so its ARC and
## STATUS sit over their columns.
func _fit_console_head() -> void:
	if _console_head_pad == null or _console_scroll == null:
		return
	var bar := _console_scroll.get_v_scroll_bar()
	_console_head_pad.visible = bar.visible
	# The row's gap before the pad comes with it: the pad itself is the bar's width less that gap.
	var gap := float((_console_head_pad.get_parent() as Control).get_theme_constant("separation"))
	_console_head_pad.custom_minimum_size.x = maxf(bar.size.x - gap, 0.0)


## A weapon's fire setting: the game's toggle steps On -> Once -> Off -> On, one step a message.
func _set_fire(slot: int, now: int, want: int) -> void:
	var order := [1, 0, -1]
	var steps := posmod(order.find(want) - order.find(now), 3)
	for i in steps:
		_act({"action": "toggle_weapon", "slot": slot})


## The Fleets column: each side's ships still fighting, with their bars; a click looks at one.
func _refresh_fleets() -> void:
	var ships := _ships_list()
	var key_parts := [int(state.get("ship", -1))]
	for i in ships.size():
		var ship: Dictionary = ships[i]
		if _alive(ship):
			var a: Dictionary = ship.get("armor", {})
			var st: Dictionary = ship.get("structure", {})
			key_parts.append("%d:%d:%d" % [i, int(a.get("now", 0)), int(st.get("now", 0))])
	var key := str(key_parts)
	if key == _fleets_key:
		return
	_fleets_key = key
	for child in _fleets_box.get_children():
		_fleets_box.remove_child(child)
		child.queue_free()
	var me := int(state.get("player", -1))
	for mine_side in [true, false]:
		var rows: Array = []
		var owner := -1
		for i in ships.size():
			var ship: Dictionary = ships[i]
			if _alive(ship) and _mine(ship) == mine_side:
				rows.append(i)
				if not bool(ship.get("planet", false)):
					owner = int(ship.get("owner", -1))
		if rows.is_empty():
			continue
		if owner < 0:
			owner = me if mine_side else (int(state.get("defender", -1)) if me == int(state.get("attacker", -1)) else int(state.get("attacker", -1)))
		var head := _label("%s   %d" % [_side_name(owner), rows.size()], 13, AMBER if mine_side else _color(_ship(rows[0])).lightened(0.25))
		_fleets_box.add_child(head)
		for i: int in rows:
			var ship: Dictionary = ships[i]
			var row_style: StringName = &"RowOpen" if i == int(state.get("ship", -1)) else &"Row"
			var row := _panel(row_style)
			var row_box: StyleBox = row.get_theme_stylebox("panel", row_style)
			if row_box != null: # compact rows: a long fleet still shows most of its ships
				row_box = row_box.duplicate()
				row_box.content_margin_top = 2
				row_box.content_margin_bottom = 3
				row.add_theme_stylebox_override("panel", row_box)
			row.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
			row.tooltip_text = "Look at it"
			var v := VBoxContainer.new()
			v.add_theme_constant_override("separation", 2)
			row.add_child(v)
			var name := _label(String(ship.get("name", "")), 11, AMBER if i == int(state.get("ship", -1)) else TEXT)
			name.clip_text = true
			v.add_child(name)
			var bars := _bars_control(Vector2(200, 5))
			v.add_child(bars)
			_set_bars(bars, _view_ship(ship))
			row.gui_input.connect(func(event: InputEvent):
				var b := event as InputEventMouseButton
				if b != null and b.button_index == MOUSE_BUTTON_LEFT and b.pressed and _ships.has(i):
					_cam = _ships[i].shown
					_cam_goal = Vector2.INF
					_place_world()
					row.accept_event())
			_fleets_box.add_child(row)


## A line of the battle's log from an effect the rules played (beams, launches, deaths, retreats).
func _log_event(event: Dictionary) -> void:
	var kind := String(event.get("kind", ""))
	var line := ""
	match kind:
		"beam":
			if bool(event.get("missile", false)):
				return
			var shots: Array = event.get("shots", [])
			var names: Array = []
			for shot: Dictionary in shots:
				var n := "%d %s" % [int(shot.get("count", 0)), String(shot.get("name", ""))]
				if not names.has(n):
					names.append(n)
			var damage := 0
			var before: Dictionary = event.get("before", {})
			if not before.is_empty() and not shots.is_empty():
				var after: Dictionary = (shots.back() as Dictionary).get("after", before)
				damage = (int(before.get("armor", 0)) + int(before.get("structure", 0))) - (int(after.get("armor", 0)) + int(after.get("structure", 0)))
			line = "%s fires %s at %s%s" % [_log_name(int(event.get("from", -1))), ", ".join(names), _log_name(int(event.get("to", -1))),
				(": %d damage" % damage) if damage > 0 else ": no damage"]
		"missile_launch":
			if bool(event.get("at_missile", false)):
				return
			line = "%s launches %d %s at %s" % [_log_name(int(event.get("from", -1))), int(event.get("count", 0)), String(event.get("name", "")),
				_log_name(int(event.get("to", -1)))]
		"destroyed":
			line = "%s destroyed" % _log_name(int(event.get("ship", -1)))
		"retreat":
			line = "%s retreats" % _log_name(int(event.get("ship", -1)))
		_:
			return
	_log_lines.append(line)
	if _log_lines.size() > 200:
		_log_lines.pop_front()
	if _log_text != null:
		_log_text.text = "\n".join(_log_lines)


func _log_name(index: int) -> String:
	var ship := _ship(index)
	if ship.is_empty():
		return "?"
	var c := AMBER if _mine(ship) else _color(ship).lightened(0.3)
	return "[color=#%s]%s[/color]" % [c.to_html(false), String(ship.get("name", "")).replace("[", "(")]


## Console placement, after Clear Field's: the console along the bottom between the frame's
## corners, the Fleets column on the right above it, the round box top left, the log under it.
func _layout_console() -> void:
	var edge := _edge()
	var inset := float(get_theme_constant("inset", "Screen"))
	var corner := (inset if inset > 0.0 else 6.0) + 6.0
	_console.custom_minimum_size.x = size.x - 2.0 * edge
	_console.reset_size()
	_console.position = Vector2(edge, size.y - edge - _console.size.y)
	_top_left.reset_size()
	_top_left.position = Vector2(edge, edge)
	# The Fleets column docked in the top right corner, down to the console (owner 2026-11-24).
	_dock_style(_fleets_panel, &"Pocket")
	_pad_from_frame(_fleets_pad, _fleets_panel, true, true)
	var bottom := _console.position.y - _grow(_console, 1) - _grow(_fleets_panel, 3) + (_shared_bar() if not tee.is_empty() else -8.0)
	_fleets_scroll.custom_minimum_size = Vector2(0, 40)
	_fleets_panel.custom_minimum_size.y = maxf(bottom - edge, 120.0)
	_fleets_panel.reset_size()
	_fleets_panel.position = Vector2(size.x - edge - _fleets_panel.size.x, edge)
	_log_panel.hide()
	_console_rule.visible = not tee.is_empty()
	_console_rule_thin.visible = tee.is_empty()
	if _warn_panel.visible:
		var tab_top := _console.position.y - _grow(_console, 1)
		_warn_panel.position = Vector2(roundf((size.x - _warn_panel.size.x) / 2.0),
			lerpf(tab_top + 4.0, tab_top - _warn_panel.size.y - 6.0, clampf(_warn_anim, 0.0, 1.0)))
