extends PanelContainer
## The galaxy's top bar (WP3.1b, WP3.3d; laid out for the design pass, WP3.3f; themed, WP3.3g):
## Game, the race and stardate, the empire's figures each in its own slot with the game's icon
## (treasury, command points, food, freighters, research), and Turn. Game drops the game menu
## (game_menu). A click on the treasury drops the tax rates down (tax_panel; it was opened by hovering, a click pinned the
## menu); the rate itself is not on the bar (owner, 2026-11-12). Command points open their
## breakdown, research opens research. The bar sits in a pocket of the theme's screen frame.

signal command(dict: Dictionary)
signal action(name: String)

const Themes := preload("../themes.gd")
const WARNING_COLOR := Color(1.0, 0.45, 0.35)

@onready var row: HBoxContainer = $Row
@onready var date_label: Label = $Row/Empire/Date
@onready var money: Button = $Row/Money
@onready var command_label: Button = $Row/Command
@onready var food_label: Button = $Row/Food
@onready var freighters_label: Button = $Row/Freighters
@onready var research: Button = $Row/Research
@onready var game_button: Button = $Row/Game

var art: Node # the bar's icons are the theme art's (Themes.icon), not the art service's

var tax_rate := 0 # the rate in force (the tax drop-down arms it)


## WP6.5: the legacy galaxy's top-bar lights, before TURN: a dot in each player's banner colour for
## those who have ended their turn (hotseat, network), and a "!" for those asking for an audience.
const BANNER_COLORS := [Color(0.86, 0.2, 0.18), Color(0.95, 0.85, 0.25), Color(0.3, 0.8, 0.3), Color(0.78, 0.8, 0.84),
	Color(0.35, 0.45, 0.95), Color(0.65, 0.42, 0.25), Color(0.7, 0.35, 0.85), Color(1.0, 0.6, 0.15)]
var _lights: TurnPips
var chat_button: Button


## The CHAT button: network games only; the unread count while lines wait.
func set_chat(network: bool, unread: int, open: bool) -> void:
	chat_button.visible = network
	chat_button.text = "CHAT (%d)" % unread if unread > 0 else "CHAT"
	chat_button.set_pressed_no_signal(open)


## The other humans' turn state (play-test 2026-11-29, owner): one pip per other human in their
## banner colour, stacked to the bar's inner height (one fills it, two share it), dim while they
## play, bright once they've ended the turn. Outside TURN, always there in hotseat and network games.
class TurnPips extends Control:
	const BANNER := [Color(0.86, 0.2, 0.18), Color(0.95, 0.85, 0.25), Color(0.3, 0.8, 0.3), Color(0.78, 0.8, 0.84),
		Color(0.35, 0.45, 0.95), Color(0.65, 0.42, 0.25), Color(0.7, 0.35, 0.85), Color(1.0, 0.6, 0.15)]
	var pips: Array = [] # {color, done, name, race}

	func show_players(players: Array) -> void:
		pips = players
		visible = not pips.is_empty()
		var lines: Array = pips.map(func(p: Dictionary) -> String:
			return "%s (%s): %s" % [str(p.get("name", "")), str(p.get("race", "")), "turn ended" if p.get("done", false) else "still playing"])
		tooltip_text = "\n".join(lines)
		queue_redraw()

	func _draw() -> void:
		var n := pips.size()
		if n == 0:
			return
		var gap := 2.0
		var h := (size.y - gap * float(n - 1)) / float(n)
		for i in n:
			var p: Dictionary = pips[i]
			var c: Color = BANNER[clampi(int(p.get("color", 0)), 0, 7)]
			var r := Rect2(0.0, float(i) * (h + gap), size.x, h)
			draw_rect(r, c if p.get("done", false) else Color(c.darkened(0.55), 0.55))
			draw_rect(r, c.darkened(0.35), false, 1.0)


func _ready() -> void:
	_lights = TurnPips.new()
	_lights.name = "Lights"
	_lights.custom_minimum_size = Vector2(12, 0)
	_lights.size_flags_vertical = Control.SIZE_FILL
	_lights.mouse_filter = Control.MOUSE_FILTER_PASS
	_lights.hide()
	$Row.add_child(_lights)
	$Row.move_child(_lights, $Row/Turn.get_index() + 1) # outside TURN, away from the research readout
	game_button.pressed.connect(func(): action.emit("game_menu"))
	# Play-test 2026-11-29 (owner): the network game's chat, mid-turn (chat_panel.gd).
	chat_button = Button.new()
	chat_button.name = "Chat"
	chat_button.text = "CHAT"
	chat_button.focus_mode = Control.FOCUS_NONE
	chat_button.theme_type_variation = game_button.theme_type_variation
	chat_button.custom_minimum_size = game_button.custom_minimum_size
	chat_button.toggle_mode = true
	chat_button.hide()
	chat_button.pressed.connect(func(): action.emit("chat"))
	$Row.add_child(chat_button)
	$Row.move_child(chat_button, game_button.get_index() + 1)
	# TURN ends the turn, or as TO DO (n) drops the to-do list first (WP3.4d).
	$Row/Turn.pressed.connect(func(): action.emit("turn"))
	# The tax rate drops down on a click, as command points and research (owner, 2026-11-13).
	money.pressed.connect(func(): action.emit("tax_rate"))
	# Freighters: the game's scrap step (SCREEN_SCRAP_FREIGHTERS, 35), as the legacy figure.
	freighters_label.pressed.connect(func(): command.emit({"verb": "open", "screen": 35}))
	# Command points and research drop down from the bar and stay on the galaxy (WP3.3g).
	research.pressed.connect(func(): action.emit("research"))
	command_label.pressed.connect(func(): action.emit("command_points"))
	for button: Button in find_children("*", "Button", true, false):
		if button.has_meta("key"):
			var key := InputEventKey.new()
			key.keycode = OS.find_keycode_from_string(String(button.get_meta("key")))
			button.shortcut = Shortcut.new()
			button.shortcut.events = [key]
		if button.get_meta("passive", false):
			button.button_mask = 0 # a figure, not a control: it shows its tooltip and nothing else
	Themes.glowing(game_button)
	_restyle()


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and is_node_ready():
		for b: Control in [money, command_label, food_label, freighters_label, research]:
			b.custom_minimum_size.x = 0.0 # the held widths, measured again in the new theme's fonts
		_restyle()
		_hold_widths()


## The theme's layout: the bar's height, its gaps, its place under the screen frame, the icons.
func _restyle() -> void:
	var inset := get_theme_constant("inset", "Screen")
	var height := get_theme_constant("bar_height", "Screen")
	row.add_theme_constant_override("separation", get_theme_constant("edge_gap", "Screen"))
	offset_top = inset - 3 if inset > 0 else 6
	for child: Control in row.get_children():
		child.custom_minimum_size.y = height
		if child is Button and child.has_meta("icon"):
			var b: Button = child
			b.icon = Themes.icon(String(b.get_meta("icon")), get_theme_constant("icon_height", "Screen"))
			b.expand_icon = false
		if child is Button and child.get_meta("passive", false):
			child.remove_theme_stylebox_override("hover") # the old theme's, after a switch
			child.add_theme_stylebox_override("hover", child.get_theme_stylebox("normal"))
	Themes.glow(game_button)


## Lights Game while its menu is down.
func show_game_menu(open: bool) -> void:
	game_button.set_pressed_no_signal(open)
	Themes.glow(game_button)




## The `empire` snapshot: what the legacy side bar shows (WP3.3d).
## The to-do list's count (WP3.4d): TURN reads TO DO (n) while items wait.
func show_todo(open: int) -> void:
	$Row/Turn.text = "TO DO (%d)" % open if open > 0 else "TURN"


func show_empire(empire: Dictionary) -> void:
	if not empire.get("ok", false):
		return
	date_label.text = "%s   Stardate %.1f" % [empire.race, float(empire.stardate) / 10.0]
	money.text = "%s BC (%s)" % [_thousands(int(empire.bc)), _signed(int(empire.surplus_bc))]
	money.tooltip_text = "Treasury and income per turn; tax %d%%. Click for the tax rate" % int(empire.tax_rate)
	tax_rate = int(empire.tax_rate)
	_warn(money, int(empire.bc) < 0 or int(empire.surplus_bc) < 0)
	var spare := int(empire.command_points) - int(empire.command_points_used)
	command_label.text = "%s (%d)" % [_signed(spare), int(empire.command_points)]
	_warn(command_label, spare < 0)
	food_label.text = _signed(int(empire.surplus_food))
	_warn(food_label, int(empire.surplus_food) < 0)
	freighters_label.text = "%s (%d)" % [_signed(int(empire.surplus_freighters)), int(empire.freighters)]
	_warn(freighters_label, int(empire.surplus_freighters) < 0)
	research.text = _research_text(empire.research)
	_lights.show_players(empire.get("players_turn", []))
	_hold_widths()


## The readouts keep the widest they have been (owner, 2026-11-20: research going to "none" after
## a discovery narrowed the centred bar, and everything on it, and the research window under its
## right end, shifted left). Taken afresh on a theme change.
func _hold_widths() -> void:
	for b: Control in [money, command_label, food_label, freighters_label, research]:
		b.custom_minimum_size.x = maxf(b.custom_minimum_size.x, b.get_minimum_size().x)


## As the side bar's research box: a breakthrough, nothing researched, or the research points with
## the turns to the next discovery (and the chance of it next turn).
func _research_text(box: Dictionary) -> String:
	var points := "%s %s" % [_thousands(int(box.produced)), box.unit]
	match box.state:
		"breakthrough", "none":
			return box.text
		"turns":
			var chance := "   %d%%" % int(box.chance) if int(box.chance) > 0 else ""
			return "%s   %s%s" % [points, box.text, chance]
		"complete":
			return "%s   %d%%" % [points, int(box.chance)]
		_:
			return "0 %s" % box.unit


func _warn(control: Control, on: bool) -> void:
	for color in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		if on:
			control.add_theme_color_override(color, WARNING_COLOR)
		else:
			control.remove_theme_color_override(color)


static func _signed(value: int) -> String:
	return ("+" if value >= 0 else "-") + _thousands(absi(value))


static func _thousands(value: int) -> String:
	var digits := str(absi(value))
	var out := ""
	while digits.length() > 3:
		out = "," + digits.substr(digits.length() - 3) + out
		digits = digits.substr(0, digits.length() - 3)
	return ("-" if value < 0 else "") + digits + out
