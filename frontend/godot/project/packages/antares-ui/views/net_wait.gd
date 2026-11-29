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
var _panel: PanelContainer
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
	_chat.custom_minimum_size = Vector2(620, 220)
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
			_chat.append_text("[b]%s:[/b] %s\n" % [str(l.get("name", "")).xml_escape(), str(l.get("text", "")).xml_escape()])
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
	_panel.reset_size()
	_panel.position = (size - _panel.size) * 0.5


func close() -> void:
	hide()
	closed.emit()
