extends PanelContainer
## The Multiplayer setup (WP6.1b, D31): the legacy MULTI-PLAYER GAME SET UP screen (multplay.cpp)
## as a panel over the title backdrop. A connection (LAN, Online, Hotseat), then Start New Game,
## Load Game or Join Game. Start goes on to the new game's options (new_game.gd, galaxy only);
## Load lists the multiplayer saves (game types 1-3) and, for LAN and Online, asks the session's
## name; Join goes to the legacy game list. The hosting, joining and race picks that follow are
## the legacy screens for now.

signal command(dict: Dictionary)
signal closed

var art: Node

const CONNECTIONS := [
	["lan", "LAN", "Players on this local network find the game by themselves."],
	["online", "ONLINE", "Every player connects to the same router (interface router in antares.cfg)."],
	["hotseat", "HOTSEAT", "Players take turns on this computer."],
]

var _setup := {} # the `mp_setup` query's answer
var _connection := "lan"
var _busy := false
var _loading := false # the Load list is showing
var _saves: Array = []
var _load_name := ""

var _body: VBoxContainer
var _note: Label
var _cancel: Button


func _ready() -> void:
	theme_type_variation = &"Pane"
	get_viewport().size_changed.connect(_fit)
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 12)
	add_child(outer)
	var title := Label.new()
	title.theme_type_variation = &"Heading"
	title.text = "MULTIPLAYER"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	outer.add_child(title)
	_body = VBoxContainer.new()
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 10)
	outer.add_child(_body)
	_note = Label.new()
	_note.add_theme_color_override("font_color", Color(1, 0.55, 0.4))
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD
	_note.hide()
	outer.add_child(_note)
	var foot := HBoxContainer.new()
	foot.alignment = BoxContainer.ALIGNMENT_CENTER
	outer.add_child(foot)
	_cancel = _button("CANCEL", _go_back)
	foot.add_child(_cancel)


func _button(text: String, on_press: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(220, 42)
	button.pressed.connect(on_press)
	return button


## Opened when the game's screen is the multiplayer setup.
func open() -> void:
	_busy = false
	_loading = false
	_note.hide()
	show()
	_fit()
	command.emit({"verb": "query", "what": "mp_setup", "_reply_to": "show_setup"})


func close() -> void:
	hide()
	closed.emit()


func _fit() -> void:
	if not visible:
		return
	var view := get_viewport_rect().size
	var w := minf(view.x * 0.9, 760.0)
	custom_minimum_size = Vector2(w, 0)
	reset_size()
	position = (view - size) * 0.5


func show_setup(result: Dictionary) -> void:
	if not result.get("ok", false):
		_show_note(str(result.get("message", "The multiplayer setup could not be read.")))
		return
	_setup = result
	_connection = str(result.get("connection", "lan"))
	_load_name = str(result.get("net_game_name", ""))
	_rebuild()


func _rebuild() -> void:
	for child in _body.get_children():
		_body.remove_child(child)
		child.queue_free()
	if _loading:
		_build_load()
	else:
		_build_choices()
	_cancel.text = "BACK" if _loading else "CANCEL"
	_fit.call_deferred()


func _build_choices() -> void:
	# Play-test 2026-11-29 (owner): the connections and the game's actions in two frames of their own,
	# as the new game's pages, their buttons one size and in line, row for row.
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 24)
	_body.add_child(row)
	var left := _column("CONNECTION")
	row.add_child(_framed(left))
	var group := ButtonGroup.new()
	for item: Array in CONNECTIONS:
		var choice := _button(item[1], func(): pass)
		choice.toggle_mode = true
		choice.button_group = group
		choice.button_pressed = item[0] == _connection
		choice.tooltip_text = item[2]
		var key: String = item[0]
		choice.pressed.connect(func(): _select(key))
		left.add_child(choice)
	var right := _column("GAME")
	row.add_child(_framed(right))
	var start := _button("START NEW GAME", func(): _choose("start"))
	right.add_child(start)
	var load := _button("LOAD GAME", _open_load)
	load.disabled = not _setup.get("has_saves", false)
	load.tooltip_text = "" if not load.disabled else "There are no multiplayer saves."
	right.add_child(load)
	var join := _button("JOIN GAME", func(): _choose("join"))
	join.disabled = _connection == "hotseat"
	right.add_child(join)
	# What the chosen connection means, under both frames.
	var about := Label.new()
	about.autowrap_mode = TextServer.AUTOWRAP_WORD
	about.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	about.custom_minimum_size.x = 2 * 220 + 24 + 2 * 24
	for item: Array in CONNECTIONS:
		if item[0] == _connection:
			about.text = item[2]
	if _connection == "online":
		about.text += "\n" + ("Router: %s" % str(_setup.get("router", "")) if _setup.get("router_configured", false) \
			else "No router is set yet: online play is off until one is.")
	_body.add_child(about)


## A frame's column: its heading, then its buttons (each _button's size).
func _column(heading_text: String) -> VBoxContainer:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	var heading := Label.new()
	heading.theme_type_variation = &"Name"
	heading.text = heading_text
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(heading)
	return column


## As the new game's pages: a sub-frame ("Row" panel) round a group.
func _framed(content: Control) -> PanelContainer:
	var frame := PanelContainer.new()
	frame.theme_type_variation = &"Row"
	frame.add_child(content)
	return frame


func _select(connection: String) -> void:
	if _busy or connection == _connection:
		return
	_connection = connection
	_note.hide()
	command.emit({"verb": "mp_choose", "connection": connection, "action": "select", "_reply_to": "_selected"})
	_rebuild()


func _selected(result: Dictionary) -> void:
	if not result.get("ok", false):
		_show_note(str(result.get("message", result.get("error", ""))))
		return
	command.emit({"verb": "query", "what": "mp_setup", "_reply_to": "show_setup"})


func _choose(action: String) -> void:
	if _busy:
		return
	_busy = true
	_note.hide()
	command.emit({"verb": "mp_choose", "connection": _connection, "action": action, "_reply_to": "_done"})


func _done(result: Dictionary) -> void:
	_busy = false
	if not result.get("ok", false):
		_show_note(str(result.get("message", result.get("error", "That didn't work."))))


func _go_back() -> void:
	if _loading:
		_loading = false
		_note.hide()
		_rebuild()
		return
	_choose("cancel")


# ---- Load (Load_Multi_Player_Game_Screen) ----

func _open_load() -> void:
	if _busy:
		return
	_loading = true
	_note.hide()
	_rebuild()
	command.emit({"verb": "query", "what": "saves", "_reply_to": "_show_saves"})


func _show_saves(result: Dictionary) -> void:
	_saves = []
	for slot: Dictionary in result.get("slots", []):
		var type := int(slot.get("type", -1))
		if type >= 1 and type <= 3:
			_saves.append(slot)
	if _loading:
		_rebuild()


func _build_load() -> void:
	var heading := Label.new()
	heading.theme_type_variation = &"Name"
	heading.text = "Load a %s game" % {"lan": "LAN", "online": "online", "hotseat": "hotseat"}.get(_connection, "")
	_body.add_child(heading)
	if _connection != "hotseat":
		var name_row := HBoxContainer.new()
		name_row.add_theme_constant_override("separation", 8)
		var label := Label.new()
		label.text = "Net game name"
		name_row.add_child(label)
		var edit := LineEdit.new()
		edit.max_length = 8
		edit.text = _load_name
		edit.custom_minimum_size.x = 220
		edit.text_changed.connect(func(text: String): _load_name = text)
		name_row.add_child(edit)
		_body.add_child(name_row)
	if _saves.is_empty():
		var none := Label.new()
		none.text = "There are no multiplayer saves."
		_body.add_child(none)
		return
	for slot: Dictionary in _saves:
		var index := int(slot.get("slot", -1))
		var line := Button.new()
		line.focus_mode = Control.FOCUS_NONE
		line.alignment = HORIZONTAL_ALIGNMENT_LEFT
		line.custom_minimum_size = Vector2(0, 38)
		var kind: String = {1: "Hotseat", 2: "LAN", 3: "Online"}.get(int(slot.get("type", 0)), "")
		line.text = "%d.  %s   (%s, %s)" % [index + 1, str(slot.get("description", "")), kind, str(slot.get("date", ""))]
		line.pressed.connect(func(): _load(index))
		_body.add_child(line)


func _load(slot: int) -> void:
	if _busy:
		return
	if _connection != "hotseat" and _load_name.strip_edges() == "":
		_show_note("Name the network game first.")
		return
	_busy = true
	_note.hide()
	var dict := {"verb": "mp_load", "slot": slot, "_reply_to": "_done"}
	if _connection != "hotseat":
		dict["name"] = _load_name.strip_edges()
	command.emit(dict)


func _show_note(text: String) -> void:
	_note.text = text
	_note.visible = text != ""
	_fit.call_deferred()


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if not visible or key == null or not key.pressed or key.echo:
		return
	if get_viewport().gui_get_focus_owner() is LineEdit:
		if key.keycode == KEY_ESCAPE:
			get_viewport().gui_release_focus()
			get_viewport().set_input_as_handled()
		return
	match key.keycode:
		KEY_ESCAPE:
			_go_back()
		KEY_S:
			if not _loading:
				_choose("start")
		KEY_L:
			if not _loading and _setup.get("has_saves", false):
				_open_load()
		KEY_J:
			if not _loading and _connection != "hotseat":
				_choose("join")
		_:
			return
	get_viewport().set_input_as_handled()
