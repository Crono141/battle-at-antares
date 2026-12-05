extends Control
## The network next-turn wait (WP6.5, D32): the legacy "Network Players" screen as a native view.
## The game spins on its wait (netturn.cpp) and posts a "net_wait" snapshot (native.cpp
## Net_Wait_Tick): the humans, who has ended the turn, and the chat lines. A line typed here goes to
## the other players (net_chat). The view closes when the turn comes ({"active": false}).
## WP6.10: pastimes (pastimes/pastimes.gd) picked from their cards in the top-right pane and played
## in the 4:3 area; one pauses when the pointer leaves the area or the window, and stops while the
## view is closed (it is kept, so it resumes at the next wait).

signal command(dict: Dictionary)
signal closed

var art: Node

const BANNER_COLORS := [Color(0.86, 0.2, 0.18), Color(0.95, 0.85, 0.25), Color(0.3, 0.8, 0.3), Color(0.78, 0.8, 0.84),
	Color(0.35, 0.45, 0.95), Color(0.65, 0.42, 0.25), Color(0.7, 0.35, 0.85), Color(1.0, 0.6, 0.15)]

var state := {}
var _panel: PanelContainer # bottom right: the turn's players, then the chat (half the screen's height)
var _top_panel: PanelContainer # top right: kept for the pastime picker (WP6.10)
var _game_area: PanelContainer # the left 4:3 area (WP6.10)
var _title: Label
var _players: VBoxContainer
const ChatBox := preload("chat_box.gd")
var _box: VBoxContainer # chat_box.gd
var _line: LineEdit # the box's (the smokes check its focus)
var _chat_state := {} # the "chat" snapshot (WP6.13), when the frontend has one
# WP6.10: the pastimes, picked from their cards in the top-right pane and played in the 4:3 area.
const Pastimes := preload("res://pastimes/pastimes.gd")
var _placeholder: Label
var _cards: HFlowContainer
var _pastimes := {} # id -> the pastime's root Control, kept so a game resumes at the next wait
var _pastime_id := ""
var _pointer_in := false
# Play-test 2026-11-30 (owner, items 17 and 24): the step from the wait to the next turn. No
# blocking banner (the turn's popups came up over it): the view closes as before and a picture of
# it fades out on top, letting input through; a small stardate toast fades on the galaxy under any
# popup; the last player to end the turn never sees the wait. The players' pips are the galaxy bar's.
const FADE_S := 0.4
const TOAST_S := 1.8
## Play-test item 64 (owner, 2026-12-05): what each human is doing (the game's net_status.h keys),
## a courtesy to those not fighting, in 1-3 words and without star names.
const STATUS_TEXT := {
	"playing": "Playing turn", "turn_ended": "Turn ended", "awaiting_combat": "Awaiting combat",
	"in_combat": "In combat", "post_combat": "Post-combat", "diplomacy": "Diplomacy", "processing": "Processing",
}

## How long a wait with everyone done is held back (the last player's turn is about to come).
const ALL_DONE_GRACE_S := 0.6
const TurnPips := preload("galaxy_bar.gd").TurnPips
var _pending_open := false
var _hold_over := false # the hold has run out: show the wait even with everyone done
var _toast: Label
## The fading picture while it fades (the smoke checks it).
var fade_picture: TextureRect
## Item 57: the GAME menu (Quit Game) and its question (the smoke presses them).
var game_menu: MenuButton
var quit_confirm: ConfirmationDialog
## Item 63: hidden while a combat question is open over the galaxy.
var held_for_question := false


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var shade := ColorRect.new()
	shade.color = Color(0.02, 0.03, 0.05)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(shade)
	# Play-test 2026-11-29 (owner): a 4:3 area on the left kept for a game to play while waiting
	# (WP6.10, and others later); the turn's players and the chat on the right, the chat in the
	# bottom-right corner.
	_game_area = PanelContainer.new()
	_game_area.theme_type_variation = &"Pane"
	add_child(_game_area)
	_placeholder = Label.new()
	_placeholder.text = "While you wait: pick a pastime on the right"
	_placeholder.theme_type_variation = &"Dim"
	_placeholder.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_placeholder.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_game_area.add_child(_placeholder)
	# Item 14 (owner, 2026-11-29): the right column in two panes, both columns' tops and bottoms
	# level with the 4:3 area: the top right kept for other things (the pastime picker), the turn
	# and the chat in the bottom half.
	_top_panel = PanelContainer.new()
	_top_panel.theme_type_variation = &"Pane"
	add_child(_top_panel)
	var top := VBoxContainer.new()
	top.add_theme_constant_override("separation", 10)
	_top_panel.add_child(top)
	var top_row := HBoxContainer.new()
	top.add_child(top_row)
	var top_title := Label.new()
	top_title.theme_type_variation = &"Name"
	top_title.text = "Pastimes"
	top_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_row.add_child(top_title)
	# Play-test item 57 (owner, 2026-12-04): "There should be a game menu in the waiting room that
	# you can at least quit the game from." Quit Game asks, then leaves the session (net_leave).
	game_menu = MenuButton.new()
	game_menu.name = "GameMenu"
	game_menu.text = "GAME"
	game_menu.flat = false
	game_menu.focus_mode = Control.FOCUS_NONE
	game_menu.get_popup().add_item("Quit Game", 0)
	game_menu.get_popup().id_pressed.connect(func(id: int):
		if id == 0:
			_ask_quit())
	top_row.add_child(game_menu)
	quit_confirm = ConfirmationDialog.new()
	quit_confirm.borderless = true
	quit_confirm.dialog_text = "QUIT GAME\n\nLeave this network game and go back to the title?\nThe other players are asked whether the computer takes over your empire."
	quit_confirm.ok_button_text = "Quit Game"
	quit_confirm.confirmed.connect(func(): command.emit({"verb": "net_leave"}))
	add_child(quit_confirm)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	top.add_child(scroll)
	_cards = HFlowContainer.new()
	_cards.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cards.add_theme_constant_override("h_separation", 12)
	_cards.add_theme_constant_override("v_separation", 12)
	scroll.add_child(_cards)
	for p: Dictionary in Pastimes.available():
		_cards.add_child(_card(p))
	# The owner's rule (2026-11-30): a pastime runs while it has the keys and pauses when the
	# pointer leaves its area or the window.
	# Owner, 2026-12-01: the shmup pauses only when the pointer goes out sideways, at any height,
	# so leaving the window over the top or bottom doesn't pause it (Pastimes.window_exit_pauses).
	get_window().mouse_exited.connect(_on_window_exit)
	get_window().focus_exited.connect(_pause_pastime)
	# However the view goes (the turn, a screen change, a lost session), the pastime stops with it.
	visibility_changed.connect(func():
		if not is_visible_in_tree():
			_suspend_pastime())
	_panel = PanelContainer.new()
	_panel.theme_type_variation = &"Pane"
	add_child(_panel)
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 10)
	_panel.add_child(outer)
	_title = Label.new()
	_title.theme_type_variation = &"Heading"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	outer.add_child(_title)
	var waiting := Label.new()
	waiting.text = "Waiting for the other players to end their turn"
	waiting.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	waiting.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	waiting.theme_type_variation = &"Dim"
	outer.add_child(waiting)
	_players = VBoxContainer.new()
	_players.add_theme_constant_override("separation", 4)
	outer.add_child(_players)
	# WP6.13: the shared chat control (the global channel and the conversations, as tabs: they
	# head the chat, so no "Chat" title; item 14's halves still hold).
	_box = ChatBox.new()
	_box.log_min = Vector2(0, 20) # small: the pane's height is set by _fit
	_box.compact = true
	_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_box.command.connect(func(d: Dictionary): command.emit(d))
	outer.add_child(_box)
	_line = _box._line
	resized.connect(_fit)


## Play-test item 63 (owner, 2026-12-04): the turn's combat questions (attack, bombing) came up
## over the wait, not over the galaxy zoomed to the star as in a single-player turn. The frontend
## hides the wait while one is open (the galaxy behind it) and shows it again after.
func hold_for_question() -> void:
	held_for_question = true
	_pending_open = false # item 65: the held-back wait must not open over the question
	hide()


## A next-turn wait is on: shown, held for a question, or held back while the last player's turn
## comes (item 65: a combat question can come in that moment).
func in_wait() -> bool:
	return visible or held_for_question or not state.is_empty()


func release_question() -> void:
	held_for_question = false
	if not state.is_empty():
		show_state(state)


## Quit Game's question, in the panes' theme (a popup window doesn't inherit it), as design_list.gd.
func _ask_quit() -> void:
	var node: Node = self
	while node != null and not (node is Control and (node as Control).theme != null):
		node = node.get_parent()
	quit_confirm.theme = (node as Control).theme if node != null else null
	quit_confirm.add_theme_stylebox_override("panel", get_theme_stylebox("panel", "Pane"))
	quit_confirm.popup_centered()


## A pastime's title card as a thumbnail (owner, 2026-11-30); its name in the tooltip (the card
## carries it), or on the button when it has no card.
func _card(p: Dictionary) -> Button:
	var b := Button.new()
	b.name = "Card_" + str(p.id)
	b.tooltip_text = "%s\n%s" % [p.name, p.get("credit", "")]
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.expand_icon = true
	var picture: Texture2D = Pastimes.card_texture(p) # WP6.12: also a package's card
	if picture != null:
		b.icon = picture
	else:
		b.text = str(p.name)
	b.pressed.connect(func(): pick_pastime(str(p.id)))
	return b


## The thumbnails 4:3, as tall as the top pane allows (one row at least).
func _size_cards(pane_height: float, column: float) -> void:
	var h := clampf(pane_height - 90.0, 72.0, 180.0)
	# Two or more cards: two side by side within the pane (WP6.10: a second card wrapped below the
	# pane's bottom). The pane's padding and scroll bar take about 60 px of the column.
	if _cards.get_child_count() > 1:
		h = maxf(60.0, minf(h, (column - 60.0 - 12.0) * 0.5 * 0.75))
	for b: Button in _cards.get_children():
		b.custom_minimum_size = Vector2(h * 4.0 / 3.0, h)


## Shows the pastime in the 4:3 area (made the first time, kept after) and gives it the keys.
func pick_pastime(id: String) -> void:
	var entry: Dictionary = {}
	for p: Dictionary in Pastimes.available():
		if p.id == id:
			entry = p
	if entry.is_empty():
		return
	if _pastime_id != "" and _pastime_id != id and _pastimes.has(_pastime_id):
		var old: Control = _pastimes[_pastime_id]
		_call(old, "pastime_active", [false])
		old.hide()
	if not _pastimes.has(id):
		var game: Control = load(str(entry.script)).new()
		game.name = "Pastime_" + id
		_pastimes[id] = game
		_game_area.add_child(game)
		_call(game, "pastime_setup", [art, _pastime_snapshot()])
	_pastime_id = id
	var shown: Control = _pastimes[id]
	shown.show()
	_call(shown, "pastime_active", [true])
	_placeholder.hide()
	for card: Button in _cards.get_children():
		card.set_pressed_no_signal(card.name == "Card_" + id)
	shown.grab_focus()


## What the game lets a pastime know: the player's own colour (owner, 2026-11-30: nothing it
## doesn't already know). The newest cruiser picture is work package 3.
func _pastime_snapshot() -> Dictionary:
	var me := int(state.get("me", -1))
	for p: Dictionary in state.get("players", []):
		if int(p.get("player", -2)) == me and p.has("color"):
			return {"color": int(p.color)}
	return {}


func current_pastime() -> Control:
	return _pastimes.get(_pastime_id)


func _pause_pastime() -> void:
	var game := current_pastime()
	if game != null:
		_call(game, "pastime_pause", [])


func _on_window_exit() -> void:
	var game := current_pastime()
	if game != null and Pastimes.window_exit_pauses(game, get_global_mouse_position(), get_viewport_rect().size):
		_call(game, "pastime_pause", [])


static func _call(node: Object, method: String, args: Array) -> void:
	if node.has_method(method):
		node.callv(method, args)


func _process(_delta: float) -> void:
	var game := current_pastime()
	if game == null or not visible:
		_pointer_in = false
		return
	var point := get_global_mouse_position()
	var inside := _game_area.get_global_rect().has_point(point)
	if game.has_method("pastime_holds_pointer"):
		inside = game.pastime_holds_pointer(point) # the shmup: only leaving sideways pauses
	if _pointer_in and not inside:
		_pause_pastime()
	_pointer_in = inside


func show_state(st: Dictionary) -> void:
	if not bool(st.get("active", false)):
		var ended := state
		state = {}
		held_for_question = false
		if visible:
			turn_arrived(ended)
		else:
			if _pending_open:
				_show_toast(ended) # the last player: straight on to the turn, with the toast
			_pending_open = false
			closed.emit()
		return
	state = st
	if held_for_question:
		return # a question over the galaxy (item 63): the wait comes back when it is answered
	if not visible and _all_done(st) and not _hold_over:
		# Everyone has ended the turn, so it is about to come: hold the wait back for a moment and
		# the last player stays on the galaxy (item 23). A long turn change shows it after all.
		if not _pending_open:
			_pending_open = true
			get_tree().create_timer(ALL_DONE_GRACE_S).timeout.connect(func():
				if _pending_open and not state.is_empty():
					_pending_open = false
					_hold_over = true
					show_state(state))
		return
	_pending_open = false
	_hold_over = false
	var opening := not visible
	show()
	move_to_front()
	if opening and current_pastime() != null:
		_call(current_pastime(), "pastime_active", [true]) # paused, as it was left
	_title.text = "Stardate %.1f" % (float(st.get("stardate", 0)) / 10.0)
	for child in _players.get_children():
		_players.remove_child(child)
		child.queue_free()
	var me := int(st.get("me", -1))
	for p: Dictionary in st.get("players", []):
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		var pip := TurnPips.new() # the galaxy bar's pip: dim while they play, bright once they're done
		pip.custom_minimum_size = Vector2(12, 22)
		pip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		pip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(pip)
		pip.show_players([p])
		var who := Label.new()
		who.text = "%s, %s%s" % [str(p.get("name", "")), str(p.get("race", "")), "  (you)" if int(p.get("player", -1)) == me else ""]
		who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(who)
		var status := Label.new()
		var key := str(p.get("status", "turn_ended" if p.get("done", false) else "playing"))
		status.text = STATUS_TEXT.get(key, "Playing turn")
		status.theme_type_variation = &"Dim" if key == "turn_ended" else &"Name"
		row.add_child(status)
		_players.add_child(row)
	if _chat_state.is_empty():
		_box.set_lines(st.get("chat", [])) # no "chat" snapshot yet: the wait's own line list
	else:
		_box.set_state(_chat_state)
	if opening:
		_box.focus_line()
	_fit.call_deferred()


func _send() -> void:
	_box.send()


## The "chat" snapshot (WP6.13): the conversations and their lines.
func show_chat(st: Dictionary) -> void:
	_chat_state = st
	if _box != null:
		_box.set_state(st)


func _fit() -> void:
	# The 4:3 area first, then the right column level with it, top and bottom (item 14): the chat
	# pane in the bottom half of the column, the top pane in the top half.
	var margin := 24.0
	var gap := 20.0
	var column := clampf(size.x * 0.3, 360.0, 500.0)
	var free := Vector2(size.x - 2.0 * margin - gap - column, size.y - 2.0 * margin)
	var area := Vector2(free.x, free.x * 0.75)
	if area.y > free.y:
		area = Vector2(free.y * 4.0 / 3.0, free.y)
	var area_pos := Vector2(margin + (free.x - area.x) * 0.5, margin + (free.y - area.y) * 0.5)
	_game_area.position = area_pos
	_game_area.size = area
	var x := area_pos.x + area.x + gap
	var bottom := area_pos.y + area.y
	# Half the column each (owner, 2026-11-30: half of the screen's height left a 145 px top pane
	# at 1440x1080, where the 4:3 area is only 705 px tall). Never under what the players and chat
	# line need (small screens); the top pane gets the rest and hides when too little is left.
	var chat_height := (area.y - gap) * 0.5
	chat_height = clampf(maxf(chat_height, _panel.get_combined_minimum_size().y), 0.0, area.y)
	_panel.position = Vector2(x, bottom - chat_height)
	_panel.size = Vector2(column, chat_height)
	var top_height := area.y - chat_height - gap
	_top_panel.visible = top_height >= maxf(80.0, _top_panel.get_combined_minimum_size().y)
	_size_cards(top_height, column)
	_top_panel.position = Vector2(x, area_pos.y)
	_top_panel.size = Vector2(column, maxf(top_height, 0.0))


## Item 14's check: the three panes' edges (the smoke compares them).
func layout_edges() -> Dictionary:
	return {"area": _game_area.get_rect(), "top": _top_panel.get_rect(), "chat": _panel.get_rect(), "screen": size}


func close() -> void:
	_pending_open = false
	_suspend_pastime()
	hide()
	closed.emit()


static func _all_done(st: Dictionary) -> bool:
	var players: Array = st.get("players", [])
	if players.is_empty():
		return false
	for p: Dictionary in players:
		if not bool(p.get("done", false)):
			return false
	return true


## The turn has come (item 24): the view closes at once, as it did before item 17, so the turn's
## own screens and popups open as usual; a picture of it fades out on top, letting input through.
func turn_arrived(ended: Dictionary = {}) -> void:
	if visible:
		_fade_out_picture()
	_show_toast(ended if not ended.is_empty() else state)
	close()


func _fade_out_picture() -> void:
	var img := get_viewport().get_texture().get_image()
	if img == null or img.is_empty():
		return
	var layer := CanvasLayer.new()
	layer.layer = 100
	var pic := TextureRect.new()
	pic.name = "WaitFade"
	pic.texture = ImageTexture.create_from_image(img)
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.stretch_mode = TextureRect.STRETCH_SCALE
	pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(pic)
	pic.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	get_tree().root.add_child(layer)
	fade_picture = pic
	var tween := pic.create_tween()
	tween.tween_property(pic, "modulate:a", 0.0, FADE_S).set_trans(Tween.TRANS_SINE)
	tween.finished.connect(layer.queue_free)


## "Stardate N.N" (the new turn's) at the top of the screen, under every view and popup, fading.
func _show_toast(ended: Dictionary) -> void:
	var stardate := int(ended.get("stardate", 0)) + 1
	var host_layer := get_parent() as Control
	if stardate <= 1 or host_layer == null:
		return
	if _toast == null or not is_instance_valid(_toast):
		_toast = Label.new()
		_toast.name = "TurnToast"
		_toast.theme_type_variation = &"Heading"
		_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_toast.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
		_toast.add_theme_constant_override("outline_size", 8)
		host_layer.add_child(_toast)
	host_layer.move_child(_toast, 0) # under the views and popups
	_toast.text = "Stardate %d.%d" % [stardate / 10, stardate % 10]
	_toast.reset_size()
	_toast.position = Vector2((host_layer.size.x - _toast.size.x) * 0.5, _toast_top(host_layer))
	_toast.modulate.a = 0.0
	_toast.show()
	var tween := _toast.create_tween()
	tween.tween_property(_toast, "modulate:a", 1.0, 0.2)
	tween.tween_interval(TOAST_S - 0.8)
	tween.tween_property(_toast, "modulate:a", 0.0, 0.6)
	tween.finished.connect(_toast.hide)


## Below the galaxy's top bar, with a gap (owner, 2026-11-30: at 56 px it sat partly under it).
static func _toast_top(host_layer: Control) -> float:
	for child in host_layer.get_children():
		var bar := child as Control
		if bar != null and bar.get_script() != null and String(bar.get_script().resource_path).ends_with("galaxy_bar.gd"):
			return bar.get_rect().end.y + 16.0
	return 96.0


## The toast's text while it shows ("" otherwise; the smoke checks it).
func toast_text() -> String:
	return _toast.text if _toast != null and is_instance_valid(_toast) and _toast.visible else ""


## The wait is over: the pastime pauses, its sound stops and nothing of it runs.
func _suspend_pastime() -> void:
	var game := current_pastime()
	if game != null:
		_call(game, "pastime_active", [false])
