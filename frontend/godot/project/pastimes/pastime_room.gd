extends Control
## The title's Pastimes room (WP6.10; owner 2026-12-01: a PASTIMES button above QUIT GAME, "where
## all the games live in a selector"). The network wait's layout (views/net_wait.gd) kept as it
## is: the 4:3 area on the left for the game, the cards in the top-right pane; the bottom-right
## pane, the chat there, holds the picked game's high scores (pastimes/scores.gd) and the way back.
##
## The same pause rules as the wait: the pointer leaving the area (or what the pastime says counts
## as leaving, pastime_holds_pointer) pauses it, as does leaving the window (for the shmup only
## sideways, Pastimes.window_exit_pauses) or losing focus. A pastime's pastime_quit (the shmup's
## Esc from its pause or menu) closes the room, as does Esc with no game holding the keys.

signal closed

const Pastimes := preload("res://pastimes/pastimes.gd")
const Scores := preload("res://pastimes/scores.gd")

var art: Node
var _game_area: PanelContainer
var _placeholder: Label
var _top_panel: PanelContainer
var _cards: HFlowContainer
var _panel: PanelContainer # bottom right: the high scores and BACK
var _scores_title: Label
var _scores: GridContainer
var _back: Button
var _pastimes := {} # id -> the pastime's root Control, kept while the room is open
var _pastime_id := ""
var _shown_scores := "" # whose table is shown
var _pointer_in := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var shade := ColorRect.new()
	shade.color = Color(0.02, 0.03, 0.05)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(shade)
	_game_area = PanelContainer.new()
	_game_area.theme_type_variation = &"Pane"
	add_child(_game_area)
	_placeholder = Label.new()
	_placeholder.text = "Pick a pastime on the right"
	_placeholder.theme_type_variation = &"Dim"
	_placeholder.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_placeholder.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_game_area.add_child(_placeholder)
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
	for p: Dictionary in Pastimes.available():
		_cards.add_child(_card(p))
	_panel = PanelContainer.new()
	_panel.theme_type_variation = &"Pane"
	add_child(_panel)
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 10)
	_panel.add_child(outer)
	var heading := Label.new()
	heading.theme_type_variation = &"Heading"
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	heading.text = "High Scores"
	outer.add_child(heading)
	_scores_title = Label.new()
	_scores_title.theme_type_variation = &"Name"
	_scores_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	outer.add_child(_scores_title)
	var table_scroll := ScrollContainer.new()
	table_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	table_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	table_scroll.custom_minimum_size = Vector2(0, 36) # small: the pane's height is set by _fit
	outer.add_child(table_scroll)
	_scores = GridContainer.new()
	_scores.name = "ScoreTable"
	_scores.columns = 4
	_scores.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scores.add_theme_constant_override("h_separation", 16)
	_scores.add_theme_constant_override("v_separation", 2)
	table_scroll.add_child(_scores)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_END
	outer.add_child(row)
	_back = Button.new()
	_back.name = "Back"
	_back.text = "BACK"
	_back.focus_mode = Control.FOCUS_NONE
	_back.custom_minimum_size = Vector2(110, 36)
	_back.tooltip_text = "Back to the title (Esc)"
	_back.pressed.connect(close)
	row.add_child(_back)
	get_window().mouse_exited.connect(_on_window_exit)
	get_window().focus_exited.connect(_pause_pastime)
	resized.connect(_fit)
	var list := Pastimes.available()
	_show_scores(str(list[0].id) if not list.is_empty() else "")
	_fit.call_deferred()


func _exit_tree() -> void:
	if get_window().mouse_exited.is_connected(_on_window_exit):
		get_window().mouse_exited.disconnect(_on_window_exit)
	if get_window().focus_exited.is_connected(_pause_pastime):
		get_window().focus_exited.disconnect(_pause_pastime)


func close() -> void:
	for game: Control in _pastimes.values():
		_call(game, "pastime_active", [false])
	closed.emit()
	queue_free()


## As the wait's cards: the title card as a thumbnail, or the name when it has none.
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


func _size_cards(pane_height: float, column: float) -> void:
	var h := clampf(pane_height - 90.0, 72.0, 180.0)
	if _cards.get_child_count() > 1:
		h = maxf(60.0, minf(h, (column - 60.0 - 12.0) * 0.5 * 0.75))
	for b: Button in _cards.get_children():
		b.custom_minimum_size = Vector2(h * 4.0 / 3.0, h)


func pick_pastime(id: String) -> void:
	var entry := _entry(id)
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
		_call(game, "pastime_setup", [art, {}]) # nothing of a game crosses over on the title
		if game.has_signal("pastime_quit"):
			game.pastime_quit.connect(close)
		if game.has_signal("scores_changed"):
			game.scores_changed.connect(func(): _show_scores(id))
	_pastime_id = id
	var shown: Control = _pastimes[id]
	shown.show()
	_call(shown, "pastime_active", [true])
	_placeholder.hide()
	for card: Button in _cards.get_children():
		card.set_pressed_no_signal(card.name == "Card_" + id)
	_show_scores(id)
	shown.grab_focus()


func current_pastime() -> Control:
	return _pastimes.get(_pastime_id)


static func _entry(id: String) -> Dictionary:
	for p: Dictionary in Pastimes.available():
		if p.id == id:
			return p
	return {}


## The picked game's table: rank, name, score and the game's own column (pastimes.gd "detail").
func _show_scores(id: String) -> void:
	_shown_scores = id
	for child in _scores.get_children():
		_scores.remove_child(child)
		child.queue_free()
	var entry := _entry(id)
	_scores_title.text = str(entry.get("name", ""))
	if entry.is_empty():
		return
	var detail: Array = entry.get("detail", ["", ""])
	for h: String in ["#", "NAME", "SCORE", str(detail[1])]:
		_scores.add_child(_cell(h, &"Dim", h != "NAME"))
	var list := Scores.load_list(id)
	for i in list.size():
		var e: Dictionary = list[i]
		_scores.add_child(_cell(str(i + 1), &"Name", true))
		_scores.add_child(_cell(str(e.get("name", "")), &"", false))
		_scores.add_child(_cell(str(int(e.get("score", 0))), &"", true))
		var d: Variant = e.get(str(detail[0]), "")
		_scores.add_child(_cell(str(int(d)) if d is float else str(d), &"Dim", true))
	if list.is_empty():
		for t: String in ["", "no scores yet", "", ""]:
			_scores.add_child(_cell(t, &"Dim", false))


static func _cell(text: String, variation: StringName, right: bool) -> Label:
	var l := Label.new()
	l.text = text
	l.theme_type_variation = variation
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT if right else HORIZONTAL_ALIGNMENT_LEFT
	if not right:
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.clip_text = true
	return l


## The table's rows as text ("rank name score"; the smoke reads it).
func score_rows() -> Array:
	var rows: Array = []
	var cells := _scores.get_children()
	for i in range(4, cells.size() - 3, 4):
		rows.append("%s %s %s" % [cells[i].text, cells[i + 1].text, cells[i + 2].text])
	return rows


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
	if game == null:
		_pointer_in = false
		return
	var point := get_global_mouse_position()
	var inside := _game_area.get_global_rect().has_point(point)
	if game.has_method("pastime_holds_pointer"):
		inside = game.pastime_holds_pointer(point)
	if _pointer_in and not inside:
		_pause_pastime()
	_pointer_in = inside


## Esc that no game took (none picked, or the picked one doesn't hold the keys) goes back.
func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key and key.pressed and not key.echo and key.keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		close()


## The wait's layout (net_wait._fit): the 4:3 area, then the right column level with it, the
## scores in the bottom half and the cards in the top half.
func _fit() -> void:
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
	var low_height := (area.y - gap) * 0.5
	low_height = clampf(maxf(low_height, _panel.get_combined_minimum_size().y), 0.0, area.y)
	_panel.position = Vector2(x, bottom - low_height)
	_panel.size = Vector2(column, low_height)
	var top_height := area.y - low_height - gap
	_top_panel.visible = top_height >= maxf(80.0, _top_panel.get_combined_minimum_size().y)
	_size_cards(top_height, column)
	_top_panel.position = Vector2(x, area_pos.y)
	_top_panel.size = Vector2(column, maxf(top_height, 0.0))
