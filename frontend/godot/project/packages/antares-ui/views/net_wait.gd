extends Control
## The network next-turn wait (WP6.5, D32): the legacy "Network Players" screen as a native view.
## The game spins on its wait (netturn.cpp) and posts a "net_wait" snapshot (native.cpp
## Net_Wait_Tick): the humans, who has ended the turn, and the chat lines. A line typed here goes to
## the other players (net_chat). The view closes when the turn comes ({"active": false}).
## (Owner, 2026-11-29, for later: a game to play here while waiting, STATUS WP6.10.)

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
	var placeholder := Label.new()
	placeholder.text = "While you wait"
	placeholder.theme_type_variation = &"Dim"
	placeholder.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	placeholder.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_game_area.add_child(placeholder)
	# Item 14 (owner, 2026-11-29): the right column in two panes, both columns' tops and bottoms
	# level with the 4:3 area: the top right kept for other things (the pastime picker), the turn
	# and the chat in the bottom half.
	_top_panel = PanelContainer.new()
	_top_panel.theme_type_variation = &"Pane"
	add_child(_top_panel)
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
	_chat.custom_minimum_size = Vector2(0, 60) # small: the pane's height is set by _fit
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


func show_state(st: Dictionary) -> void:
	if not bool(st.get("active", false)):
		hide()
		state = {}
		_chat_key = ""
		closed.emit()
		return
	var opening := not visible
	state = st
	show()
	move_to_front()
	_title.text = "Stardate %.1f" % (float(st.get("stardate", 0)) / 10.0)
	for child in _players.get_children():
		_players.remove_child(child)
		child.queue_free()
	var me := int(st.get("me", -1))
	for p: Dictionary in st.get("players", []):
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		var dot := ColorRect.new()
		dot.custom_minimum_size = Vector2(14, 14)
		dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		dot.color = BANNER_COLORS[clampi(int(p.get("color", 0)), 0, 7)]
		row.add_child(dot)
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
	# pane takes half the screen's height at the bottom, the top pane the rest.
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
	# Never under what its players and chat line need (small screens); the top pane gets the rest
	# and hides when too little is left for it.
	var chat_height := clampf(size.y * 0.5, 0.0, area.y - gap - 120.0)
	chat_height = clampf(maxf(chat_height, _panel.get_combined_minimum_size().y), 0.0, area.y)
	_panel.position = Vector2(x, bottom - chat_height)
	_panel.size = Vector2(column, chat_height)
	var top_height := area.y - chat_height - gap
	_top_panel.visible = top_height >= maxf(80.0, _top_panel.get_combined_minimum_size().y)
	_top_panel.position = Vector2(x, area_pos.y)
	_top_panel.size = Vector2(column, maxf(top_height, 0.0))


## Item 14's check: the three panes' edges (the smoke compares them).
func layout_edges() -> Dictionary:
	return {"area": _game_area.get_rect(), "top": _top_panel.get_rect(), "chat": _panel.get_rect(), "screen": size}


func close() -> void:
	hide()
	closed.emit()
