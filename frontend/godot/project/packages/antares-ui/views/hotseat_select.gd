extends Control
## SELECT NEXT PLAYER (WP6.4, D32): the hotseat player switch (multplay.cpp Hotseat_Select_Player)
## as a native view. The galaxy is hidden behind it (the next player mustn't see the last one's
## map). Players still to play their turn are buttons in their banner colour; those done are
## listed greyed. A digit key picks player N, as in the original. The game leaves this screen by
## itself when one human is left or everyone has played (hotseat.cpp Enter).
## WP6.14 (owner, 2026-12-04): each player a section (leader_section.gd): the button, then the
## leader's portrait and banner side by side, as the original shows the banners.

signal command(dict: Dictionary)
signal closed

var art: Node

const BANNER_COLORS := [Color(0.86, 0.2, 0.18), Color(0.95, 0.85, 0.25), Color(0.3, 0.8, 0.3), Color(0.78, 0.8, 0.84),
	Color(0.35, 0.45, 0.95), Color(0.65, 0.42, 0.25), Color(0.7, 0.35, 0.85), Color(1.0, 0.6, 0.15)]

const Section := preload("leader_section.gd")

var _players: Array = []
var _busy := false
var _box: VBoxContainer
var _scroll: ScrollContainer
var _panel: PanelContainer
var _note: Label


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
	outer.add_theme_constant_override("separation", 12)
	_panel.add_child(outer)
	var title := Label.new()
	title.theme_type_variation = &"Heading"
	title.text = "SELECT NEXT PLAYER"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	outer.add_child(title)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	outer.add_child(_scroll)
	_box = VBoxContainer.new()
	_box.add_theme_constant_override("separation", 10)
	_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_box)
	_note = Label.new()
	_note.add_theme_color_override("font_color", Color(1, 0.55, 0.4))
	_note.hide()
	outer.add_child(_note)
	resized.connect(_fit)


func open() -> void:
	_busy = false
	_note.hide()
	show()
	_fit.call_deferred()
	command.emit({"verb": "query", "what": "hotseat_players", "_reply_to": "show_players"})


func close() -> void:
	hide()
	closed.emit()


func show_players(result: Dictionary) -> void:
	if not result.get("ok", false):
		return
	_players = result.get("players", [])
	var sections: Array = []
	for p: Dictionary in _players:
		var player := int(p.get("player", -1))
		var done: bool = p.get("done", false)
		var label := "%d.  %s, %s     Score %d%s" % [player + 1, str(p.get("name", "")), str(p.get("race", "")),
			int(p.get("score", 0)), "     (turn played)" if done else ""]
		var colour: Color = BANNER_COLORS[clampi(int(p.get("color", 0)), 0, 7)]
		sections.append(Section.build(art, p, label, colour, not done, func(): _pick(player)))
	Section.fill(_box, sections)
	_fit.call_deferred()


func _pick(player: int) -> void:
	if _busy:
		return
	_busy = true
	command.emit({"verb": "hotseat_select", "player": player, "_reply_to": "_picked"})


func _picked(result: Dictionary) -> void:
	_busy = false
	if not result.get("ok", false):
		_note.text = str(result.get("message", result.get("error", "")))
		_note.show()


func _fit() -> void:
	Section.fit_scroll(_scroll, _box, size.y - 200.0)
	_panel.reset_size()
	_panel.position = (size - _panel.size) * 0.5


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if not visible or key == null or not key.pressed or key.echo:
		return
	if key.keycode >= KEY_1 and key.keycode <= KEY_8:
		var player := int(key.keycode - KEY_1)
		for p: Dictionary in _players:
			if int(p.get("player", -1)) == player and not p.get("done", false):
				_pick(player)
				get_viewport().set_input_as_handled()
				return
