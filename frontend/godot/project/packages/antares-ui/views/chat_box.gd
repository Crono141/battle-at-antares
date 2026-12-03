extends VBoxContainer
## The network game's chat (WP6.13, owner 2026-12-03): one control for the galaxy's drop-down, the
## next-turn wait and a diplomacy meeting. Tabs along the top: the global channel, then each
## conversation (Teams-style: any player starts one with the players they pick and can invite more;
## a meeting has the conversation of its two leaders). The log shows the chosen tab's lines in the
## senders' banner colours; the line below sends to that tab (Enter keeps the keys, item 52).
## Fed the "chat" snapshot (net_chat.cpp: lines with their conversation, the conversations, the
## playing humans, "me"); sends net_chat, conv_start and conv_invite through `command`.

signal command(dict: Dictionary)

const BANNER_COLORS := [Color(0.86, 0.2, 0.18), Color(0.95, 0.85, 0.25), Color(0.3, 0.8, 0.3), Color(0.78, 0.8, 0.84),
	Color(0.35, 0.45, 0.95), Color(0.65, 0.42, 0.25), Color(0.7, 0.35, 0.85), Color(1.0, 0.6, 0.15)]

var active := 0 # the shown conversation's id (0: global)
var _state := {}
var _tabs: HFlowContainer
var _log: RichTextLabel
var _line: LineEdit
var _picker: PanelContainer # the players to start a conversation with, or to invite
var _picker_list: VBoxContainer
var _picker_title: Label
var _picker_invite := false
var _seen := {} # conversation id -> the last seq shown
var _key := ""
var log_min := Vector2(440, 220)


var compact := false # tighter spacing (the wait screen's half-column pane)


func _ready() -> void:
	add_theme_constant_override("separation", 4 if compact else 8)
	_tabs = HFlowContainer.new()
	_tabs.add_theme_constant_override("h_separation", 4)
	_tabs.add_theme_constant_override("v_separation", 4)
	add_child(_tabs)
	_log = RichTextLabel.new()
	_log.bbcode_enabled = true
	_log.scroll_following = true
	_log.custom_minimum_size = log_min
	_log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_log)
	_picker = PanelContainer.new()
	_picker.theme_type_variation = &"Row"
	_picker.hide()
	add_child(_picker)
	var pick_box := VBoxContainer.new()
	pick_box.add_theme_constant_override("separation", 4)
	_picker.add_child(pick_box)
	_picker_title = Label.new()
	_picker_title.theme_type_variation = &"Dim"
	pick_box.add_child(_picker_title)
	_picker_list = VBoxContainer.new()
	pick_box.add_child(_picker_list)
	var pick_row := HBoxContainer.new()
	pick_row.add_theme_constant_override("separation", 8)
	pick_box.add_child(pick_row)
	var ok := Button.new()
	ok.text = "OK"
	ok.focus_mode = Control.FOCUS_NONE
	ok.pressed.connect(_pick_done)
	pick_row.add_child(ok)
	var cancel := Button.new()
	cancel.text = "CANCEL"
	cancel.focus_mode = Control.FOCUS_NONE
	cancel.pressed.connect(func(): _picker.hide())
	pick_row.add_child(cancel)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	add_child(row)
	_line = LineEdit.new()
	_line.max_length = 80
	_line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_line.keep_editing_on_text_submit = true # item 52: Enter sends and keeps the keys
	_line.text_submitted.connect(func(_t: String): send())
	row.add_child(_line)
	var send_button := Button.new()
	send_button.text = "SEND"
	send_button.focus_mode = Control.FOCUS_NONE
	send_button.custom_minimum_size = Vector2(100, 34)
	send_button.pressed.connect(send)
	row.add_child(send_button)
	_rebuild()


## The "chat" snapshot (or an older wait snapshot's line list: global only).
func set_state(st: Dictionary) -> void:
	_state = st
	if (st.get("convs", []) as Array).is_empty():
		active = 0 # a new session: no conversations
	if _want_conv != 0 and not _conv(_want_conv).is_empty():
		active = _want_conv
		_want_conv = 0
		_seen.erase(active)
	_rebuild()


func set_lines(lines: Array) -> void:
	var st := _state.duplicate()
	st["lines"] = lines
	set_state(st)


## Shows a conversation (a meeting's, when it opens).
func activate(conv: int) -> void:
	active = conv
	_rebuild()


func focus_line() -> void:
	if is_visible_in_tree():
		_line.grab_focus()
		_line.edit()


func send() -> void:
	var text := _line.text.strip_edges()
	if text == "":
		return
	var d := {"verb": "net_chat", "text": text}
	if active != 0:
		d["conv"] = active
	command.emit(d)
	_line.clear()
	_line.grab_focus() # SEND too: the line stays ready


## Lines not yet seen in conversations other than the one shown (the bar's count adds these).
func unread(conv: int) -> int:
	var n := 0
	for l: Dictionary in _state.get("lines", []):
		if int(l.get("conv", 0)) == conv and int(l.get("seq", 0)) > int(_seen.get(conv, 0)) and int(l.get("player", -1)) != _me():
			n += 1
	return n


func _me() -> int:
	return int(_state.get("me", -1))


func _conv(id: int) -> Dictionary:
	for c: Dictionary in _state.get("convs", []):
		if int(c.get("id", -1)) == id:
			return c
	return {}


func _name_of(player: int) -> String:
	for h: Dictionary in _state.get("humans", []):
		if int(h.get("player", -1)) == player:
			return str(h.get("name", ""))
	return "Player %d" % (player + 1)


## A conversation's tab: the other members' names.
func title(conv: Dictionary) -> String:
	var names: Array = []
	for p in conv.get("members", []):
		if int(p) != _me():
			names.append(_name_of(int(p)))
	if names.is_empty():
		return "Just you"
	return ", ".join(names)


func _rebuild() -> void:
	if _tabs == null:
		return
	var lines: Array = _state.get("lines", [])
	var key := JSON.stringify([active, lines.size(), lines.back() if not lines.is_empty() else {}, _state.get("convs", []), _seen])
	# The shown tab's lines are seen.
	var last := 0
	for l: Dictionary in lines:
		if int(l.get("conv", 0)) == active:
			last = maxi(last, int(l.get("seq", 0)))
	_seen[active] = maxi(int(_seen.get(active, 0)), last)
	if key == _key:
		return
	_key = key
	for child in _tabs.get_children():
		_tabs.remove_child(child)
		child.queue_free()
	_add_tab(0, "Global")
	for c: Dictionary in _state.get("convs", []):
		_add_tab(int(c.get("id", 0)), title(c))
	var start := Button.new()
	start.text = "+"
	start.tooltip_text = "Start a conversation with some of the players"
	start.focus_mode = Control.FOCUS_NONE
	start.pressed.connect(_open_picker.bind(false))
	_tabs.add_child(start)
	var conv := _conv(active)
	if not conv.is_empty():
		var invite := Button.new()
		invite.text = "Invite"
		invite.tooltip_text = "Add players: a new group with everyone" if bool(conv.get("pair", false)) else "Add players to this conversation"
		invite.focus_mode = Control.FOCUS_NONE
		invite.pressed.connect(_open_picker.bind(true))
		_tabs.add_child(invite)
	_log.clear()
	var shown := 0
	for l: Dictionary in lines:
		if int(l.get("conv", 0)) != active:
			continue
		var c: Color = BANNER_COLORS[clampi(int(l.get("color", 3)), 0, 7)] if int(l.get("color", -1)) >= 0 else Color(0.8, 0.8, 0.8)
		_log.append_text("[color=#%s][b]%s:[/b][/color] %s\n" % [c.to_html(false), str(l.get("name", "")).xml_escape(), str(l.get("text", "")).xml_escape()])
		shown += 1
	if shown == 0:
		_log.append_text("[color=#8a8a8a]%s[/color]" % ("No messages yet." if active == 0 else "Only the members see this conversation."))
	_line.placeholder_text = "Say something to everyone" if active == 0 else "Say something to " + title(conv)


func _add_tab(id: int, text: String) -> void:
	var b := Button.new()
	b.toggle_mode = true
	b.button_pressed = id == active
	var n := unread(id) if id != active else 0
	b.text = text + (" (%d)" % n if n > 0 else "")
	b.theme_type_variation = &"Toggle"
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(func():
		activate(id)
		focus_line())
	_tabs.add_child(b)


func _open_picker(invite: bool) -> void:
	_picker_invite = invite
	for child in _picker_list.get_children():
		_picker_list.remove_child(child)
		child.queue_free()
	var conv := _conv(active)
	var members: Array = conv.get("members", []) if invite else []
	for h: Dictionary in _state.get("humans", []):
		var p := int(h.get("player", -1))
		if p == _me() or members.has(p) or members.has(float(p)):
			continue
		var box := CheckBox.new()
		box.text = "%s, %s" % [str(h.get("name", "")), str(h.get("race", ""))]
		box.set_meta("player", p)
		box.add_theme_color_override("font_color", BANNER_COLORS[clampi(int(h.get("color", 3)), 0, 7)])
		_picker_list.add_child(box)
	_picker_title.text = (("Add to a new group with them:" if bool(conv.get("pair", false)) else "Invite to this conversation:") if invite else "Start a conversation with:") if _picker_list.get_child_count() > 0 else "No other players to add."
	_picker.show()


func _pick_done() -> void:
	var picked: Array = []
	for box: CheckBox in _picker_list.get_children():
		if box.button_pressed:
			picked.append(int(box.get_meta("player")))
	_picker.hide()
	if picked.is_empty():
		return
	var conv := _conv(active)
	if _picker_invite and not bool(conv.get("pair", false)):
		for p: int in picked:
			command.emit({"verb": "conv_invite", "conv": active, "player": p})
		return
	if _picker_invite:
		for p in conv.get("members", []):
			if int(p) != _me():
				picked.append(int(p)) # Teams-style: adding to a one-to-one makes a new group with everyone
	if picked.size() == 1:
		# One person: their one-to-one (a meeting's conversation), opened or reopened.
		command.emit({"verb": "conv_pair", "player": picked[0]})
		_want_conv = 0x80000000 | (1 << picked[0]) | (1 << _me())
		return
	var mask := 0
	for p: int in picked:
		mask |= 1 << p
	command.emit({"verb": "conv_start", "players": mask})
	_want_newest = true


var _want_newest := false # after conv_start: show the new conversation when it arrives
var _want_conv := 0 # a one-to-one asked for: shown when it arrives


func _process(_delta: float) -> void:
	if not _want_newest:
		return
	var mine: Array = (_state.get("convs", []) as Array).filter(func(c: Dictionary) -> bool: return not bool(c.get("pair", false)))
	if not mine.is_empty():
		var newest := int(mine.back().get("id", 0))
		if newest != active and _seen.get(newest, -1) == -1:
			_want_newest = false
			activate(newest)
			focus_line()
