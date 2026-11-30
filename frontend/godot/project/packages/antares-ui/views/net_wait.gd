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
var _chat: RichTextLabel
var _line: LineEdit
var _chat_key := ""
# WP6.10: the pastimes, picked from their cards in the top-right pane and played in the 4:3 area.
const Pastimes := preload("res://pastimes/pastimes.gd")
var _placeholder: Label
var _cards: HFlowContainer
var _pastimes := {} # id -> the pastime's root Control, kept so a game resumes at the next wait
var _pastime_id := ""
var _pointer_in := false
# Play-test 2026-11-30 (owner): "Starting Next Round" over the dimmed screen for 2 s when the turn
# comes, input held, before the galaxy shows; and the players' pips as on the galaxy bar.
const ROUND_BANNER_S := 2.0
const TurnPips := preload("galaxy_bar.gd").TurnPips
var _banner: Label
var _banner_gen := 0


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
	var top_title := Label.new()
	top_title.theme_type_variation = &"Name"
	top_title.text = "Pastimes"
	top.add_child(top_title)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	top.add_child(scroll)
	_cards = HFlowContainer.new()
	_cards.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cards.add_theme_constant_override("h_separation", 12)
	_cards.add_theme_constant_override("v_separation", 12)
	scroll.add_child(_cards)
	for p: Dictionary in Pastimes.LIST:
		_cards.add_child(_card(p))
	# The owner's rule (2026-11-30): a pastime runs while it has the keys and pauses when the
	# pointer leaves its area or the window.
	get_window().mouse_exited.connect(_pause_pastime)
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
	var chat_title := Label.new()
	chat_title.theme_type_variation = &"Name"
	chat_title.text = "Chat"
	outer.add_child(chat_title)
	_chat = RichTextLabel.new()
	_chat.bbcode_enabled = true
	_chat.scroll_following = true
	_chat.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_chat.custom_minimum_size = Vector2(0, 36) # small: the pane's height is set by _fit
	outer.add_child(_chat)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	outer.add_child(row)
	_line = LineEdit.new()
	_line.max_length = 80
	_line.placeholder_text = "Say something to the other players"
	_line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_line.text_submitted.connect(func(_t: String): _send())
	row.add_child(_line)
	var send := Button.new()
	send.text = "SEND"
	send.focus_mode = Control.FOCUS_NONE
	send.custom_minimum_size = Vector2(110, 36)
	send.pressed.connect(_send)
	row.add_child(send)
	resized.connect(_fit)
	_banner = Label.new()
	_banner.name = "RoundBanner"
	_banner.text = "Starting Next Round"
	_banner.theme_type_variation = &"Heading"
	_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_banner.set_anchors_preset(Control.PRESET_FULL_RECT)
	_banner.add_theme_font_size_override("font_size", 48)
	_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_banner.hide()
	add_child(_banner)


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
	if ResourceLoader.exists(str(p.card)):
		b.icon = load(str(p.card))
	else:
		b.text = str(p.name)
	b.pressed.connect(func(): pick_pastime(str(p.id)))
	return b


## The thumbnails 4:3, as tall as the top pane allows (one row at least).
func _size_cards(pane_height: float) -> void:
	var h := clampf(pane_height - 90.0, 72.0, 180.0)
	for b: Button in _cards.get_children():
		b.custom_minimum_size = Vector2(h * 4.0 / 3.0, h)


## Shows the pastime in the 4:3 area (made the first time, kept after) and gives it the keys.
func pick_pastime(id: String) -> void:
	var entry: Dictionary = {}
	for p: Dictionary in Pastimes.LIST:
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
	_pastime_id = id
	var shown: Control = _pastimes[id]
	shown.show()
	_call(shown, "pastime_active", [true])
	_placeholder.hide()
	for card: Button in _cards.get_children():
		card.set_pressed_no_signal(card.name == "Card_" + id)
	shown.grab_focus()


func current_pastime() -> Control:
	return _pastimes.get(_pastime_id)


func _pause_pastime() -> void:
	var game := current_pastime()
	if game != null:
		_call(game, "pastime_pause", [])


static func _call(node: Object, method: String, args: Array) -> void:
	if node.has_method(method):
		node.callv(method, args)


func _process(_delta: float) -> void:
	var game := current_pastime()
	if game == null or not visible:
		_pointer_in = false
		return
	var inside := _game_area.get_global_rect().has_point(get_global_mouse_position())
	if _pointer_in and not inside:
		_pause_pastime()
	_pointer_in = inside


func show_state(st: Dictionary) -> void:
	if not bool(st.get("active", false)):
		state = {}
		_chat_key = ""
		if visible and not round_banner_shown():
			start_round_banner()
		elif not visible:
			closed.emit()
		return
	var opening := not visible or round_banner_shown()
	_end_banner_early()
	state = st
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
		status.text = "turn ended" if p.get("done", false) else "still playing"
		status.theme_type_variation = &"Dim" if p.get("done", false) else &"Name"
		row.add_child(status)
		_players.add_child(row)
	var lines: Array = st.get("chat", [])
	var key := JSON.stringify(lines)
	if key != _chat_key:
		_chat_key = key
		_chat.clear()
		for l: Dictionary in lines:
			var c: Color = BANNER_COLORS[clampi(int(l.get("color", 3)), 0, 7)] if int(l.get("color", -1)) >= 0 else Color(0.8, 0.8, 0.8)
			_chat.append_text("[color=#%s][b]%s:[/b][/color] %s\n" % [c.to_html(false), str(l.get("name", "")).xml_escape(), str(l.get("text", "")).xml_escape()])
	if opening:
		_line.grab_focus()
	_fit.call_deferred()


func _send() -> void:
	var text := _line.text.strip_edges()
	if text == "":
		return
	command.emit({"verb": "net_chat", "text": text})
	_line.clear()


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
	_size_cards(top_height)
	_top_panel.position = Vector2(x, area_pos.y)
	_top_panel.size = Vector2(column, maxf(top_height, 0.0))


## Item 14's check: the three panes' edges (the smoke compares them).
func layout_edges() -> Dictionary:
	return {"area": _game_area.get_rect(), "top": _top_panel.get_rect(), "chat": _panel.get_rect(), "screen": size}


func close() -> void:
	_end_banner_early()
	_suspend_pastime()
	hide()
	closed.emit()


## The turn has come: the panes go, "Starting Next Round" shows over the shade for ROUND_BANNER_S
## with input held (the view still covers the screen), then the view closes onto the galaxy.
func start_round_banner() -> void:
	_suspend_pastime()
	for pane: Control in [_game_area, _top_panel, _panel]:
		pane.hide()
	_banner.show()
	move_to_front()
	_banner_gen += 1
	var gen := _banner_gen
	await get_tree().create_timer(ROUND_BANNER_S).timeout
	if gen != _banner_gen or not _banner.visible:
		return
	_end_banner_early()
	hide()
	closed.emit()


func round_banner_shown() -> bool:
	return visible and _banner.visible


func _end_banner_early() -> void:
	_banner_gen += 1
	_banner.hide()
	for pane: Control in [_game_area, _top_panel, _panel]:
		pane.show()
	_fit()


## While the banner shows, keys don't reach the galaxy behind (its bar's shortcuts, the turn key).
func _input(event: InputEvent) -> void:
	if round_banner_shown() and event is InputEventKey:
		get_viewport().set_input_as_handled()


## The wait is over: the pastime pauses, its sound stops and nothing of it runs.
func _suspend_pastime() -> void:
	var game := current_pastime()
	if game != null:
		_call(game, "pastime_active", [false])
