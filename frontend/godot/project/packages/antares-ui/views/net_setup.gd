extends Control
## The network setup's waits (WP6.8, D32): the legacy status screens (initializing, joining, the
## galaxy being generated, the game being received, the other players choosing their races) and
## the host's waiting-for-joiners screen with START NET GAME, as one native view. The game posts a
## "net_setup" snapshot while it waits (native.cpp Net_Setup_Tick); when the snapshots stop the
## wait is over and the view hides itself.

signal command(dict: Dictionary)
signal closed

var art: Node

const BANNER_COLORS := [Color(0.86, 0.2, 0.18), Color(0.95, 0.85, 0.25), Color(0.3, 0.8, 0.3), Color(0.78, 0.8, 0.84),
	Color(0.35, 0.45, 0.95), Color(0.65, 0.42, 0.25), Color(0.7, 0.35, 0.85), Color(1.0, 0.6, 0.15)]

var state := {}
var _panel: PanelContainer
var _title: Label
var _text: Label
var _start: Button
var _games: VBoxContainer
var _cancel: Button
var _games_key := ""
# WP6.14: a loaded game's empires as leader sections (leader_section.gd), scrolling when many.
const Section := preload("leader_section.gd")
var _leaders_scroll: ScrollContainer
var _leaders_box: VBoxContainer
var _since := 0.0 # seconds since the last snapshot


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var shade := ColorRect.new()
	shade.color = Color(0.0, 0.0, 0.0, 0.25) # the animated title shows through (play-test 2026-11-29)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(shade)
	_panel = PanelContainer.new()
	_panel.theme_type_variation = &"Pane"
	_panel.custom_minimum_size = Vector2(520, 0)
	add_child(_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	_panel.add_child(box)
	_title = Label.new()
	_title.theme_type_variation = &"Heading"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_title)
	_text = Label.new()
	_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_text)
	_start = Button.new()
	_start.text = "START NET GAME"
	_start.focus_mode = Control.FOCUS_NONE
	_start.custom_minimum_size = Vector2(220, 40)
	_start.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_start.pressed.connect(func(): command.emit({"verb": "net_setup_start"}))
	box.add_child(_start)
	# The join list: one button per game found (net_setup_choose join), and CANCEL.
	_games = VBoxContainer.new()
	_games.add_theme_constant_override("separation", 6)
	box.add_child(_games)
	_cancel = Button.new()
	_cancel.text = "CANCEL"
	_cancel.focus_mode = Control.FOCUS_NONE
	_cancel.custom_minimum_size = Vector2(160, 36)
	_cancel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_cancel.pressed.connect(func(): command.emit({"verb": "net_setup_choose", "action": "cancel"}))
	box.add_child(_cancel)
	resized.connect(_fit)
	hide()


func show_state(st: Dictionary) -> void:
	_since = 0.0
	if not bool(st.get("active", false)):
		close()
		return
	state = st
	show()
	move_to_front()
	var game_name := str(st.get("game", ""))
	_title.text = "HOTSEAT GAME" if str(st.get("stage", "")) == "hotseat" else "NETWORK GAME" + (": " + game_name if game_name != "" else "")
	_text.text = str(st.get("text", ""))
	_start.visible = bool(st.get("start", false))
	_cancel.visible = bool(st.get("cancel", false))
	var games: Array = st.get("games", [])
	var players: Array = st.get("players", [])
	var hotseat: Array = st.get("hotseat", [])
	var key := JSON.stringify([games, players, hotseat, st.get("begin", false), st.get("can_add", false)])
	if key != _games_key and str(st.get("stage", "")) == "hotseat":
		# The hotseat setup (HOTPOP::Hotseat_Screen): the players added, ADD PLAYER, BEGIN GAME.
		_games_key = key
		for child in _games.get_children():
			_games.remove_child(child)
			child.queue_free()
		for p: Dictionary in hotseat:
			var row := Label.new()
			row.text = "%s, %s" % [str(p.get("name", "")), str(p.get("race", ""))]
			row.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			row.add_theme_color_override("font_color", BANNER_COLORS[clampi(int(p.get("color", 0)), 0, 7)])
			_games.add_child(row)
		var buttons := HBoxContainer.new()
		buttons.alignment = BoxContainer.ALIGNMENT_CENTER
		buttons.add_theme_constant_override("separation", 12)
		_games.add_child(buttons)
		if bool(st.get("can_add", false)):
			var add := Button.new()
			add.text = "ADD PLAYER"
			add.focus_mode = Control.FOCUS_NONE
			add.custom_minimum_size = Vector2(180, 40)
			add.pressed.connect(func(): command.emit({"verb": "net_setup_choose", "action": "add"}))
			buttons.add_child(add)
		var begin_game := Button.new()
		begin_game.text = "BEGIN GAME"
		begin_game.focus_mode = Control.FOCUS_NONE
		begin_game.custom_minimum_size = Vector2(180, 40)
		begin_game.pressed.connect(func(): command.emit({"verb": "net_setup_choose", "action": "begin"}))
		buttons.add_child(begin_game)
	elif key != _games_key and not players.is_empty():
		# A loaded game's empires (Choose_Network_Plyrs_Screen): the ones not yet taken.
		_games_key = key
		for child in _games.get_children():
			_games.remove_child(child)
			child.queue_free()
		# WP6.14 (owner, 2026-12-04): each empire a section: its button, then the leader's portrait
		# and banner side by side; a taken one is shown dimmed (another player has it).
		_leaders_scroll = ScrollContainer.new()
		_leaders_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		_leaders_scroll.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		_games.add_child(_leaders_scroll)
		_leaders_box = VBoxContainer.new()
		_leaders_box.add_theme_constant_override("separation", 10)
		_leaders_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_leaders_scroll.add_child(_leaders_box)
		var sections: Array = []
		for p: Dictionary in players:
			var taken := bool(p.get("taken", false))
			var label := "%s, %s%s" % [str(p.get("name", "")), str(p.get("race", "")), "  (taken)" if taken else ""]
			var colour: Color = BANNER_COLORS[clampi(int(p.get("color", 0)), 0, 7)]
			var index := int(p.get("player", -1))
			sections.append(Section.build(art, p, label, colour, not taken,
				func(): command.emit({"verb": "net_setup_choose", "action": "player", "index": index})))
		Section.fill(_leaders_box, sections)
		if bool(st.get("begin", false)):
			var begin := Button.new()
			begin.text = "BEGIN GAME"
			begin.focus_mode = Control.FOCUS_NONE
			begin.custom_minimum_size = Vector2(220, 40)
			begin.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
			begin.pressed.connect(func(): command.emit({"verb": "net_setup_choose", "action": "begin"}))
			_games.add_child(begin)
	elif key != _games_key:
		_games_key = key
		for child in _games.get_children():
			_games.remove_child(child)
			child.queue_free()
		for g: Dictionary in games:
			var b := Button.new()
			b.text = String(g.get("name", ""))
			b.focus_mode = Control.FOCUS_NONE
			b.custom_minimum_size = Vector2(360, 36)
			b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
			var index := int(g.get("index", -1))
			b.pressed.connect(func(): command.emit({"verb": "net_setup_choose", "action": "join", "index": index}))
			_games.add_child(b)
		if games.is_empty() and str(st.get("stage", "")) == "join_list":
			var none := Label.new()
			none.text = "No games found yet"
			none.theme_type_variation = &"Dim"
			none.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			_games.add_child(none)
	_fit.call_deferred()


## The join list's game buttons (the smokes press one).
func game_buttons() -> Array:
	return _games.get_children().filter(func(c: Node) -> bool: return c is Button)


func _process(delta: float) -> void:
	if not visible:
		return
	_since += delta
	# The legacy loop is over: the next screen takes it from here. 8 s, not less: generating the
	# galaxy is one long call without ticks (play-test 2026-11-29: the legacy "generating" picture
	# showed when this was 1.5 s); a native screen coming up closes the view at once (frontend).
	if _since > 8.0:
		close()


func _fit() -> void:
	if is_instance_valid(_leaders_scroll) and _leaders_scroll.is_inside_tree():
		Section.fit_scroll(_leaders_scroll, _leaders_box, size.y - 260.0)
	_panel.reset_size()
	_panel.position = (size - _panel.size) * 0.5


func close() -> void:
	if not visible:
		return
	hide()
	state = {}
	_games_key = ""
	closed.emit()
