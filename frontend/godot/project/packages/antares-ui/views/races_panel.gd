extends "side_panel.gd"

## Race Relations (WP3.7, the owner's mockup "Native Races.png"): the legacy Races screen as a
## panel that flies out from the right, against the side tabs. The galaxy is not moved (owner).
## The other empires (up to 7) as one scrolling column of slots: the ruler's portrait in the
## empire's colour, the relations bar and word, the treaties (or No contact), and the player's
## spies against that empire as the screen's spy icons with ESPIONAGE / SABOTAGE / HIDE (their
## mission). Spies move as on the screen and as Colonies moves colonists (owner): a click on an icon
## picks it and the ones right of it up onto the pointer, a click on another empire's icons or the
## spies at home puts them down (Esc or a right click puts them back). Eliminated empires keep their slot:
## the portrait under the red Eliminated sign (races.lbx 31), No contact. A click on a slot picks the
## empire; the fixed bottom has BONUSES (spy and agent), the spies at home, and the actions, each
## armed and then done on the empire clicked: AUDIENCE (the native diplomacy window), REPORT
## (its report beside the panel), DECLARE WAR (carried out next turn, the game's question) and
## IGNORE / LISTEN.
const PointerCarry := preload("pointer_carry.gd")

signal command(dict: Dictionary)
signal width_changed

const Themes := preload("../themes.gd")
const WIDTH := 540.0 # wider (owner, 2026-11-20): each card's REPORT tab, its full-height portrait
const TREATY_LINES := 4 # the most a card's treaty text has: treaty, research, trade, tribute
const MISSION_HEIGHT := 24.0
const REPORT_TAB_WIDTH := 30.0
const MISSIONS := ["ESPIONAGE", "SABOTAGE", "HIDE"]
const ELIMINATED_SIGN := 31 # races.lbx: the red Eliminated sign over a portrait
const HOME := -1 # a spy strip's owner: the spies at home
const MAX_SPIES := 63 # home and each empire hold 63 at most (the game's count is six bits)
const FULL_COLOR := Color(1.0, 0.75, 0.3)

var art: Node
var races: Array = []
var result := {}
var picked := -1
## The action armed (owner, 2026-11-20: every action in two clicks, the action then the empire,
## not the picked one): "AUDIENCE", "REPORT", "DECLARE WAR", "IGNORE", or "".
var armed_action := ""
const ACTION_LABELS := {"AUDIENCE": "AUDIENCE", "DECLARE WAR": "DECLARE WAR", "IGNORE": "IGNORE / LISTEN"}

var _slots: VBoxContainer
var _bonuses: Label
var _agents: Label
var _home_strip: Control
var _strips: Array[Control] = [] # every spy strip shown (the drop targets)
var _carry := {} # {from, n, view}: spies on the pointer
var _buttons := {}


func _ready() -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	var header := HBoxContainer.new()
	box.add_child(header)
	var title := Label.new()
	title.theme_type_variation = &"Heading"
	title.text = "Race Relations"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	var close_button := _button("X", "Close (Esc)")
	close_button.custom_minimum_size = Vector2(34, 30)
	close_button.pressed.connect(close)
	header.add_child(close_button)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.clip_contents = true # (the default) _strip_at relies on it
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(scroll)
	_slots = VBoxContainer.new()
	_slots.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_slots.add_theme_constant_override("separation", 6)
	scroll.add_child(_slots)
	var fixed := PanelContainer.new()
	fixed.theme_type_variation = &"Row"
	box.add_child(fixed)
	var bottom := VBoxContainer.new()
	bottom.add_theme_constant_override("separation", 4)
	fixed.add_child(bottom)
	_bonuses = Label.new()
	_bonuses.theme_type_variation = &"Name"
	bottom.add_child(_bonuses)
	var home := HBoxContainer.new()
	home.add_theme_constant_override("separation", 8)
	bottom.add_child(home)
	_agents = Label.new()
	_agents.theme_type_variation = &"Dim"
	home.add_child(_agents)
	_home_strip = _SpyStrip.new()
	_home_strip.owner_player = HOME
	_home_strip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_home_strip.grabbed.connect(_pick_up)
	home.add_child(_home_strip)
	var grid := GridContainer.new()
	grid.columns = 3 # AUDIENCE, DECLARE WAR, IGNORE / LISTEN in one row; REPORT is on each card
	grid.add_theme_constant_override("h_separation", 6)
	grid.add_theme_constant_override("v_separation", 6)
	box.add_child(grid)
	for pair in [["AUDIENCE", "Then click the empire to talk with"],
			["DECLARE WAR", "Then click the empire to declare war on (carried out next turn)"],
			["IGNORE", "Then click the empire whose messages to ignore (one ignored already is listened to again)"]]:
		var b := _button(pair[0], pair[1])
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var key := String(pair[0])
		b.text = ACTION_LABELS[key]
		b.toggle_mode = true
		b.tooltip_text += " (Esc or a right click: not now)"
		Themes.glowing(b)
		b.toggled.connect(func(on: bool): _arm(key if on else ""))
		grid.add_child(b)
		_buttons[key] = b
	resized.connect(func():
		if _report != null and _report.visible:
			(func(): _report.place(get_global_rect())).call_deferred() # the report keeps beside the panel
		if visible and not _closing and _rect.size.x > 0.0:
			if _tween == null or not _tween.is_running():
				preload("../themes.gd").move_x(self, _rect.end.x - size.x)
			width_changed.emit())


func open_panel(area: Rect2) -> void:
	var width := _wanted_width(area)
	open_in(Rect2(area.end.x - width, area.position.y, width, area.size.y))
	refresh()


func _wanted_width(area: Rect2) -> float:
	custom_minimum_size.x = 0.0
	return minf(maxf(WIDTH, get_combined_minimum_size().x), area.size.x - 16.0)


func panel_width() -> float:
	return _rect.end.x - rest_left()


## The galaxy isn't fitted for this panel (owner): no star clicks to answer.
func select_star(_star: int) -> bool:
	return false


func refresh() -> void:
	command.emit({"verb": "query", "what": "races", "_reply_to": "show_races"})


var _report_allowed := true


func show_races(answer: Dictionary) -> void:
	if not answer.get("ok", false):
		return
	result = answer
	races = answer.races
	# No REPORT under a rule that hides other empires' techs (diplomacy noreport, as the Races
	# screen leaves its REPORT button out).
	_report_allowed = answer.get("report", true)
	if picked < 0:
		for r: Dictionary in races:
			if r.contact and not r.eliminated:
				picked = int(r.player)
				break
	# Flat values with a sign, as the Races screen prints them (Redone 2.0.3, fdc68696).
	_bonuses.text = "BONUSES   %s %+d   %s %+d" % [String(answer.spy_bonus_label).strip_edges().trim_suffix(":"), int(answer.spy_bonus),
		String(answer.agent_bonus_label).strip_edges().trim_suffix(":"), int(answer.agent_bonus)]
	_home_strip.setup(art, int(answer.get("spy_icon", -1)), int(answer.agents))
	_show_home_count(int(answer.agents))
	_home_strip.held = int(_carry.n) if not _carry.is_empty() and int(_carry.from) == HOME else 0
	_clear(_slots)
	_strips = [_home_strip]
	# From the top down (owner, 2026-11-19: met empires sat below empty No-contact rows, in player
	# order): the empires met, then the eliminated, then those not met, each in player order.
	var rank := func(r: Dictionary) -> int:
		return 2 if not r.contact else (1 if r.eliminated else 0)
	var ordered: Array = races.duplicate()
	ordered.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return rank.call(a) < rank.call(b) or (rank.call(a) == rank.call(b) and int(a.player) < int(b.player)))
	for r: Dictionary in ordered:
		_slots.add_child(_slot(r))
	_update_buttons()


func _slot(r: Dictionary) -> Control:
	var p := int(r.player)
	var met: bool = r.contact and not r.eliminated
	var eliminated: bool = r.eliminated
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"RowOpen" if p == picked else &"Row"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.gui_input.connect(func(event: InputEvent):
		var mb := event as InputEventMouseButton
		if mb and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT and met:
			if armed_action != "":
				if _can_act(armed_action, r):
					var action := armed_action
					_arm("")
					_act(action, p)
				return
			picked = p
			show_races(result))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(row)
	# Every card as tall as the fullest one can be (owner, 2026-11-20: portraits were sized by each
	# card's own lines), the portrait and the bar at that height.
	var card_height := _card_height()
	# REPORT down the card's left side, as the screen's side tabs (owner, 2026-11-20): one click
	# opens this empire's report beside the panel; again, or the report's X, closes it.
	if met and _report_allowed:
		var tab: Button = preload("side_tab.gd").new()
		tab.label = "REPORT"
		tab.tooltip_text = "%s's report: its techs, ruler, spies and relations" % String(r.race)
		tab.toggle_mode = true
		tab.focus_mode = Control.FOCUS_NONE
		tab.size_flags_vertical = Control.SIZE_EXPAND_FILL
		row.add_child(tab)
		tab.custom_minimum_size = Vector2(REPORT_TAB_WIDTH, 0.0)
		tab.set_pressed_no_signal(_report != null and _report.visible and int(_report.player) == p)
		tab.pressed.connect(func():
			if _report != null and _report.visible and int(_report.player) == p:
				close_report()
			else:
				_act("REPORT", p))
	else:
		var spacer := Control.new()
		spacer.custom_minimum_size = Vector2(REPORT_TAB_WIDTH, card_height)
		spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(spacer)
	# The ruler's portrait in the empire's colour.
	var colors: Array = preload("../galaxy.gd").PLAYER_COLORS
	var frame := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0, 0, 0, 0.6)
	style.set_border_width_all(3)
	style.border_color = colors[int(r.color) % 8] if met else Color(0.3, 0.3, 0.3)
	frame.add_theme_stylebox_override("panel", style)
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(frame)
	var portrait: TextureRect = preload("sprite_rect.gd").new()
	portrait.custom_minimum_size = Vector2(card_height * 290.0 / 322.0, card_height) # RACESEL.LBX's 290x322
	portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	portrait.mouse_filter = Control.MOUSE_FILTER_IGNORE
	portrait.bind(art)
	if met or eliminated:
		var large: Dictionary = r.get("portrait_large", {})
		if large.is_empty():
			portrait.show_sprite("RACES.LBX", int(r.portrait))
		else:
			portrait.show_sprite(String(large.lbx), int(large.entry)) # the race select screen's, sharper
	frame.add_child(portrait)
	if eliminated:
		var sign_rect: TextureRect = preload("sprite_rect.gd").new()
		sign_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		sign_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		sign_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		sign_rect.bind(art)
		sign_rect.show_sprite("RACES.LBX", ELIMINATED_SIGN)
		frame.add_child(sign_rect)
	# The relations bar: red (hate) to green (harmony), the mark at the relation.
	var bar := _RelationBar.new()
	bar.value = float(int(r.relations) + 100) / 200.0
	bar.shown = met
	bar.custom_minimum_size = Vector2(10, card_height)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(bar)
	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.custom_minimum_size.y = card_height
	info.add_theme_constant_override("separation", 2)
	info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(info)
	var name_label := Label.new()
	name_label.theme_type_variation = &"Name"
	name_label.clip_text = true
	var no_contact := String(result.get("no_contact", "No contact")).replace("^", "").strip_edges()
	name_label.text = ("%s (%s)" % [String(r.ruler), String(r.race)]) if met or eliminated else no_contact
	if p == picked:
		name_label.add_theme_color_override("font_color", get_theme_color("font_pressed_color", "Button"))
	info.add_child(name_label)
	if eliminated:
		var gone := Label.new()
		gone.theme_type_variation = &"Dim"
		gone.text = no_contact
		gone.add_theme_font_size_override("font_size", 13)
		info.add_child(gone)
	if not met:
		return panel
	var treaty := Label.new()
	treaty.theme_type_variation = &"Dim"
	treaty.text = String(r.treaty) + "   ·   " + String(r.relation).strip_edges()
	if r.get("ignoring", false):
		treaty.text += "   ·   " + String(result.get("ignoring_label", "Ignoring")).strip_edges()
	if r.get("war_declared", false) and not r.get("at_war", false):
		treaty.text += "   ·   War next turn"
	treaty.add_theme_font_size_override("font_size", 13)
	treaty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	treaty.size_flags_vertical = Control.SIZE_EXPAND_FILL # the room of four lines, the spies and missions at the bottom
	info.add_child(treaty)
	# Spies against this empire: their icons, the mission switch.
	var spies := HBoxContainer.new()
	spies.add_theme_constant_override("separation", 4)
	info.add_child(spies)
	var strip := _SpyStrip.new()
	strip.owner_player = p
	strip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	strip.setup(art, int(result.get("spy_icon", -1)), int(r.spies))
	strip.held = int(_carry.n) if not _carry.is_empty() and int(_carry.from) == p else 0
	strip.tooltip_text = "Your spies on them: %d (theirs on you: %d)\nClick spies to pick them up, then click another empire or home" % [int(r.spies), int(r.their_spies)]
	strip.grabbed.connect(_pick_up)
	_strips.append(strip)
	spies.add_child(strip)
	var missions := HBoxContainer.new()
	missions.add_theme_constant_override("separation", 2)
	info.add_child(missions)
	for m in MISSIONS.size():
		var b := _button(MISSIONS[m], "Their mission")
		b.toggle_mode = true
		b.add_theme_font_size_override("font_size", 11)
		b.custom_minimum_size.y = MISSION_HEIGHT
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.set_pressed_no_signal(int(r.mission) == m)
		Themes.glow(b)
		var mission := m
		b.pressed.connect(func(): command.emit({"verb": "set_spies", "player": p, "mission": mission, "_reply_to": "_after_command"}))
		missions.add_child(b)
	return panel


func _race(p: int) -> Dictionary:
	for r: Dictionary in races:
		if int(r.player) == p:
			return r
	return {}


## Each action is enabled while some empire can take it (it picks its empire itself).
func _update_buttons() -> void:
	for key: String in _buttons:
		var any := races.any(func(x: Dictionary) -> bool: return _can_act(key, x))
		(_buttons[key] as Button).disabled = not any
		if not any and armed_action == key:
			_arm("")


## Whether `race` can take `action`: an empire met; war on one not at war nor declared on already.
func _can_act(action: String, race: Dictionary) -> bool:
	if race.is_empty() or not race.contact or race.eliminated:
		return false
	if action == "DECLARE WAR":
		return not race.get("at_war", false) and not race.get("war_declared", false)
	return true


## An action armed (or "" for none): the next click on an empire that can take it does it.
func _arm(action: String) -> void:
	armed_action = action
	for key: String in _buttons:
		var b: Button = _buttons[key]
		b.set_pressed_no_signal(key == action)
		b.text = "PICK AN EMPIRE…" if key == action else ACTION_LABELS[key]
		Themes.glow(b)


func _act(key: String, player: int) -> void:
	match key:
		"AUDIENCE":
			command.emit({"verb": "audience", "player": player, "_reply_to": "_after_command"})
		"REPORT":
			picked = player
			_open_report(player)
			show_races(result) # the card's tab lit
		"DECLARE WAR":
			command.emit({"verb": "declare_war", "player": player, "_reply_to": "_after_command"})
		"IGNORE":
			command.emit({"verb": "toggle_ignore", "player": player, "_reply_to": "_after_command"})


# ---- The report flyout (owner, 2026-11-20: REPORT fell back to the legacy screen) ----

var _report: PanelContainer


func _open_report(player: int) -> void:
	if _report == null:
		_report = preload("race_report.gd").new()
		_report.art = art
		_report.name = "RaceReport"
		# Its queries' answers come back to this panel (the view that sent them), relayed.
		_report.command.connect(func(dict: Dictionary):
			if dict.has("_reply_to"):
				dict["_reply_to"] = "_report_" + String(dict["_reply_to"]).trim_prefix("_")
			command.emit(dict))
		add_child(_report)
		_report.closed.connect(func():
			if is_inside_tree() and not result.is_empty():
				show_races(result)) # the card's tab unlit
	_report.open_for(player, get_global_rect())


func close_report() -> void:
	if _report:
		_report.close()


func _report_show_report(answer: Dictionary) -> void:
	_report.show_report(answer)


func _report_show_review(answer: Dictionary) -> void:
	_report.show_review(answer)


func _report_show_help(answer: Dictionary) -> void:
	_report._show_help(answer)


func _after_command(_answer: Dictionary) -> void:
	refresh()


## Spies dragged from one strip to another, in one move (between two empires straight across,
## never through home). The game moves only what fits (63 at most); the rest stay where they were.
func _move_spies(from: int, to: int, n: int) -> void:
	if from == to or n <= 0:
		return
	command.emit({"verb": "move_spies", "from": from, "to": to, "count": n, "_reply_to": "_after_command"})


## The home count, "63 / 63 · full" (amber) when no more fit.
func _show_home_count(n: int) -> void:
	var full := n >= MAX_SPIES
	_agents.text = "Spies at home: %d / %d · full" % [n, MAX_SPIES] if full else "Spies at home: %d" % n
	if full:
		_agents.add_theme_color_override("font_color", FULL_COLOR)
	else:
		_agents.remove_theme_color_override("font_color")
	_home_strip.tooltip_text = "Your spies at home: %d (%d at most%s)\nClick spies to pick them up, then click an empire to send them" % [
		n, MAX_SPIES, ": full, spies built now are refunded half their cost" if full else ""]


# ---- Spies on the pointer ----

func _pick_up(from: int, n: int) -> void:
	if not _carry.is_empty() or n <= 0:
		return
	var view := HBoxContainer.new()
	view.top_level = true
	view.z_index = 100
	view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	view.add_theme_constant_override("separation", -14 if n > 4 else 0)
	for i in mini(n, 8):
		var icon: TextureRect = preload("sprite_rect.gd").new()
		icon.custom_minimum_size = Vector2(_SpyStrip.ICON, _SpyStrip.ICON)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon.bind(art)
		icon.show_sprite("RACES.LBX", int(result.get("spy_icon", -1)))
		view.add_child(icon)
	if n > 1:
		var label := Label.new()
		label.text = str(n)
		label.add_theme_color_override("font_outline_color", Color.BLACK)
		label.add_theme_constant_override("outline_size", 4)
		view.add_child(label)
	add_child(view)
	_carry = {"from": from, "n": n, "view": view}
	for strip: Control in _strips:
		if strip.owner_player == from:
			strip.held = n
			strip.queue_redraw()
	Input.set_default_cursor_shape(Input.CURSOR_DRAG)
	_follow_pointer()


func _follow_pointer() -> void:
	var view: Control = _carry.get("view")
	if is_instance_valid(view):
		view.global_position = get_global_mouse_position() + PointerCarry.offset(self)
	var under := _strip_at(get_global_mouse_position())
	for strip: Control in _strips:
		if is_instance_valid(strip):
			strip.set_target(not _carry.is_empty() and strip == under and strip.owner_player != int(_carry.from))


## The spy strip under `point` where it can be seen: a strip scrolled out of the empires' list is
## still laid out beyond the list's edge, over the home row, and took drops meant for home (the
## spies went to an empire out of view).
func _strip_at(point: Vector2) -> Control:
	for strip: Control in _strips:
		if not is_instance_valid(strip) or not strip.is_visible_in_tree() or not strip.get_global_rect().has_point(point):
			continue
		var shown := true
		var up := strip.get_parent() as Control
		while up != null:
			if up.clip_contents and not up.get_global_rect().has_point(point):
				shown = false
				break
			up = up.get_parent() as Control
		if shown:
			return strip
	return null


func _drop_carry() -> void:
	if _carry.is_empty():
		return
	var view: Control = _carry.get("view")
	if is_instance_valid(view):
		view.queue_free()
	_carry = {}
	for strip: Control in _strips:
		if is_instance_valid(strip):
			strip.held = 0
			strip.set_target(false)
			strip.queue_redraw()
	Input.set_default_cursor_shape(Input.CURSOR_ARROW)


func _input(event: InputEvent) -> void:
	if armed_action != "" and _carry.is_empty():
		var cancel_key := event as InputEventKey
		var cancel_click := event as InputEventMouseButton
		if (cancel_key and cancel_key.pressed and cancel_key.keycode == KEY_ESCAPE) or \
				(cancel_click and cancel_click.pressed and cancel_click.button_index == MOUSE_BUTTON_RIGHT):
			_arm("")
			get_viewport().set_input_as_handled()
		return
	if _carry.is_empty():
		return
	if event is InputEventMouseMotion:
		_follow_pointer()
		return
	var key := event as InputEventKey
	if key and key.pressed and key.keycode == KEY_ESCAPE:
		_drop_carry()
		get_viewport().set_input_as_handled()
		return
	var mb := event as InputEventMouseButton
	if mb == null or not mb.pressed or mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		return
	get_viewport().set_input_as_handled() # the click is the drop, nothing else
	var from := int(_carry.from)
	var n := int(_carry.n)
	var to := from
	if mb.button_index == MOUSE_BUTTON_LEFT:
		var under := _strip_at(mb.global_position)
		if under != null:
			to = under.owner_player
	if to == from:
		_drop_carry()
		return
	# Only what fits goes (63 at most); the rest stay on the pointer to put somewhere else, as the
	# original's drop (RACESCRN::Move_Spy_Group_From_Mouse).
	var fit := mini(n, maxi(0, MAX_SPIES - _strip_count(to)))
	if fit <= 0:
		return # full: they all stay on the pointer
	_show_moved(from, to, fit)
	_drop_carry()
	_move_spies(from, to, fit)
	if n > fit:
		_pick_up(from, n - fit)


func _strip_count(player: int) -> int:
	for strip: Control in _strips:
		if is_instance_valid(strip) and strip.owner_player == player:
			return int(strip.count)
	return 0


## The strips show the move at once (owner: the stack flashed back home until the game's answer
## came); the refresh after the commands brings the game's own counts.
func _show_moved(from: int, to: int, moved: int) -> void:
	for strip: Control in _strips:
		if not is_instance_valid(strip):
			continue
		if strip.owner_player == from:
			strip.count -= moved
		elif strip.owner_player == to:
			strip.count += moved
		strip.queue_redraw()
	if from == HOME or to == HOME:
		_show_home_count(_home_strip.count)


func _unhandled_key_input(event: InputEvent) -> void:
	if not _carry.is_empty():
		return
	super._unhandled_key_input(event)


func close() -> void:
	_drop_carry()
	_arm("")
	close_report()
	super.close()


## A card's height: its name, four treaty lines, the spy strip and the mission buttons, in the
## theme's fonts (the same for every card, whatever it shows).
func _card_height() -> float:
	var name_font := get_theme_font("font", "Name")
	var name_size := get_theme_font_size("font_size", "Name")
	var text_font := get_theme_font("font", "Label")
	var line := text_font.get_height(13) + float(get_theme_constant("line_spacing", "Label"))
	return name_font.get_height(name_size) + line * TREATY_LINES + (_SpyStrip.ICON + 4.0) + MISSION_HEIGHT + 2.0 * 3.0


func _button(text: String, tip: String) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size.y = 32
	return b


func _clear(holder: Control) -> void:
	for child in holder.get_children():
		holder.remove_child(child)
		child.queue_free()


## The relations bar (the screen's: red at the bottom to green at the top, the slider at the
## relation).
class _RelationBar extends Control:
	var value := 0.5
	var shown := true

	func _draw() -> void:
		var steps := 24
		for i in steps:
			var t := float(i) / float(steps - 1)
			var color := Color(1.0, 0.15, 0.1).lerp(Color(1.0, 0.85, 0.1), minf(t * 2.0, 1.0)) if t < 0.5 else \
				Color(1.0, 0.85, 0.1).lerp(Color(0.2, 0.9, 0.3), (t - 0.5) * 2.0)
			if not shown:
				color = Color(0.25, 0.25, 0.25)
			var h := size.y / float(steps)
			draw_rect(Rect2(0, size.y - (i + 1) * h, size.x, h + 0.5), color)
		if shown:
			var y := size.y * (1.0 - value)
			draw_rect(Rect2(-2, y - 2, size.x + 4, 4), Color.WHITE)


## A row of spy icons (the screen's icon group): drawn side by side, overlapping when there are
## many. A click on an icon picks it and every icon to its right up (Draw_Icon_Group_Cursor);
## the held ones are left out while they ride on the pointer.
class _SpyStrip extends Control:
	signal grabbed(from: int, n: int)
	const ICON := 26.0
	var owner_player := -1
	var count := 0
	var held := 0 # picked up, on the pointer
	var _texture: Texture2D
	var _art: Node
	var _icon := -1
	var _target := false

	func _init() -> void:
		custom_minimum_size = Vector2(ICON * 3.0, ICON + 4.0)
		mouse_filter = Control.MOUSE_FILTER_STOP
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

	func setup(art: Node, icon: int, n: int) -> void:
		count = n
		_art = art
		_icon = icon
		if art != null and not art.loaded.is_connected(_on_loaded):
			art.loaded.connect(_on_loaded)
		if tooltip_text == "":
			tooltip_text = "Click spies to pick them up, then click an empire to send them"
		_on_loaded("")
		queue_redraw()

	## The icon once the art has it (pictures arrive in the background, as sprite_rect.gd's do).
	func _on_loaded(_key: String) -> void:
		if _texture == null and _art != null and _icon >= 0:
			_texture = _art.texture("RACES.LBX", _icon)
			queue_redraw()

	func set_target(on: bool) -> void:
		if on != _target:
			_target = on
			queue_redraw()

	func _spacing() -> float:
		if count <= 1:
			return ICON + 2.0
		return minf(ICON + 2.0, (size.x - ICON) / float(count - 1))

	func _draw() -> void:
		var box := Rect2(Vector2.ZERO, size)
		draw_rect(box, Color(0, 0, 0, 0.35))
		if _target:
			draw_rect(box, Color(1.0, 0.85, 0.3, 0.9), false, 2.0)
		var step := _spacing()
		for i in count - held:
			var at := Rect2(i * step, (size.y - ICON) * 0.5, ICON, ICON)
			if _texture != null:
				draw_texture_rect(_texture, at, false)
			else:
				draw_circle(at.get_center(), ICON * 0.4, Color(0.7, 0.8, 1.0))

	func _gui_input(event: InputEvent) -> void:
		var mb := event as InputEventMouseButton
		if mb == null or not mb.pressed or mb.button_index != MOUSE_BUTTON_LEFT or count - held <= 0:
			return
		if mb.position.x > (count - held - 1) * _spacing() + ICON:
			return # past the last icon
		var index := clampi(int(mb.position.x / _spacing()), 0, count - 1)
		accept_event()
		grabbed.emit(owner_player, count - index)
