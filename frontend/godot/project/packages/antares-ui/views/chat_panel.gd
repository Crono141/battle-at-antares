extends PanelContainer
## The network game's chat on the galaxy (play-test 2026-11-29, owner): drops down from the bar's
## CHAT button. The session's lines (net_chat.cpp keeps every line, not only those that arrive
## while the next-turn wait is up) in the senders' banner colours, and a line to send mid-turn
## (net_chat). Other native players see it at once; legacy players on their next-turn wait.

signal command(dict: Dictionary)
signal closed

const BANNER_COLORS := [Color(0.86, 0.2, 0.18), Color(0.95, 0.85, 0.25), Color(0.3, 0.8, 0.3), Color(0.78, 0.8, 0.84),
	Color(0.35, 0.45, 0.95), Color(0.65, 0.42, 0.25), Color(0.7, 0.35, 0.85), Color(1.0, 0.6, 0.15)]

var _log: RichTextLabel
var _line: LineEdit
var _key := ""


func _ready() -> void:
	theme_type_variation = &"Pane"
	mouse_filter = Control.MOUSE_FILTER_STOP
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	var title := Label.new()
	title.text = "CHAT"
	title.theme_type_variation = &"Name"
	box.add_child(title)
	_log = RichTextLabel.new()
	_log.bbcode_enabled = true
	_log.scroll_following = true
	_log.custom_minimum_size = Vector2(440, 220)
	box.add_child(_log)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	box.add_child(row)
	_line = LineEdit.new()
	_line.max_length = 80
	_line.placeholder_text = "Say something to the other players"
	_line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# Play-test item 52 (owner): Enter sends and the line keeps the keys for the next message.
	_line.keep_editing_on_text_submit = true
	_line.text_submitted.connect(func(_t: String): _send())
	row.add_child(_line)
	var send := Button.new()
	send.text = "SEND"
	send.focus_mode = Control.FOCUS_NONE
	send.custom_minimum_size = Vector2(100, 34)
	send.pressed.connect(_send)
	row.add_child(send)
	hide()


func show_log(lines: Array) -> void:
	var key := JSON.stringify(lines)
	if key == _key:
		return
	_key = key
	_log.clear()
	if lines.is_empty():
		_log.append_text("[color=#8a8a8a]No messages yet.[/color]")
	for l: Dictionary in lines:
		var c: Color = BANNER_COLORS[clampi(int(l.get("color", 3)), 0, 7)] if int(l.get("color", -1)) >= 0 else Color(0.8, 0.8, 0.8)
		_log.append_text("[color=#%s][b]%s:[/b][/color] %s\n" % [c.to_html(false), str(l.get("name", "")).xml_escape(), str(l.get("text", "")).xml_escape()])


func open_at(at: Vector2) -> void:
	position = at
	show()
	move_to_front()
	_line.grab_focus()


func close() -> void:
	if not visible:
		return
	hide()
	closed.emit()


func _send() -> void:
	var text := _line.text.strip_edges()
	if text == "":
		return
	command.emit({"verb": "net_chat", "text": text})
	_line.clear()
	_line.grab_focus() # SEND too: the line stays ready
