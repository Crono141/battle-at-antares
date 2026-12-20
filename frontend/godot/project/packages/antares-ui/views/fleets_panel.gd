extends "side_panel.gd"
## Fleets (WP3.5c, the owner's empire panels in notes/antares/ui-concepts.md): the legacy Fleets
## screen as a panel that flies out from the right, against the side tabs, with the native galaxy
## zoomed out beside it in place of the screen's small map. One of the player's fleets at a time
## (the `fleet` query): its ships as pictures in a grid, filtered by SUPPORT / COMBAT (the screen's
## radio buttons: one or neither), the fleet cycler (◀ ▶, `next_fleet`; with a filter on, it and the
## filter itself go only to fleets with such ships, and the panel says when there are none), and in
## a strip below the grid the hovered (else first shown) ship's detail (`ship_detail`, the screen's
## box).
##
## Ships are picked by clicking (ALL picks every one, again none). With ships picked a click on a
## star sends them there (`move`, the galaxy previews the route on the hovered star); without, a
## click on a star shows the player's fleet there. SCRAP scraps the picked ships (`scrap_ships`,
## the game's questions). RELOCATE arms the relocation mode: a star to relocate from, then the star
## to send its new ships to; the same star twice cancels (`relocate_star`). LEADERS opens the
## original Leaders screen until the Leaders panel exists.

signal command(dict: Dictionary)
## A part's help record asked for (a right click on the ship card's rows).
signal help_requested(topic: int, at: Control)
## The fleet shown (its first ship), for the galaxy's mark; -1: none.
signal fleet_marked(ship: int)
## The panel's width changed: the galaxy fits the space left of it again.
signal width_changed

const Themes := preload("../themes.gd")
const TILE := Vector2(96, 72)
const COLUMNS := 4
const DETAIL_HEIGHT := 180.0 # the strip's least height
const CARD_SCALE := 0.78
## A warship the strip is sized for: five weapons and two specials show without scrolling (at most
## half the panel's height, so the ships keep the other half on a short screen).
const SIZED_FOR := {"hull": "Battleship", "crew": "Veteran Crew", "officer": "Commander", "shield": "Class V Shield",
	"armor_name": "Zortrium Armor", "computer": "Electronic Computer", "drive": "Nuclear Drive",
	"armor": {"now": 1, "max": 1}, "structure": {"now": 1, "max": 1}, "systems": {"now": 1, "max": 1},
	"weapons": [{"name": "Laser", "count": 1, "arc": 1}, {"name": "Laser", "count": 1, "arc": 1}, {"name": "Laser", "count": 1, "arc": 1},
		{"name": "Laser", "count": 1, "arc": 1}, {"name": "Laser", "count": 1, "arc": 1}],
	"specials": [{"name": "Battle Scanner"}, {"name": "Reinforced Hull"}]}

var art: Node
var player := -1 # the player's number (the galaxy's), for "own fleet at a star"
var fleets: Array = [] # the galaxy's `fleets` list (for a star click)
var fleet := {} # the `fleet` query
var filter := "" # "", "support" or "combat"
var relocating := false
var _tiles := {} # ship id -> its toggle button
var _detail_ship := -1

var _title: Label
var _cycler_label: Label
var _grid: GridContainer
var _scroll: ScrollContainer
var _detail: VBoxContainer
var _detail_panel: PanelContainer
var _sized_for_height := 0.0 # SIZED_FOR's card, measured once
var _support: Button
var _combat: Button
var _all: Button
var _relocate: Button
var _scrap: Button
var _hint: Label
var _empty: Label # "No support fleets" / "No combat fleets"


func _ready() -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	var header := HBoxContainer.new()
	box.add_child(header)
	_title = Label.new()
	_title.theme_type_variation = &"Heading"
	_title.text = "Fleets"
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(_title)
	var leaders := _button("LEADERS", "The Leaders panel's Ship Officers, on this fleet")
	leaders.pressed.connect(func(): command.emit({"verb": "open", "screen": 29}))
	header.add_child(leaders)
	var close_button := _button("X", "Close (Esc)")
	close_button.custom_minimum_size = Vector2(34, 30)
	close_button.pressed.connect(close)
	header.add_child(close_button)
	# The fleet cycler and the filters.
	var cycler := HBoxContainer.new()
	box.add_child(cycler)
	var previous := _button("◀", "The previous fleet")
	previous.pressed.connect(func(): _cycle(1))
	cycler.add_child(previous)
	_cycler_label = Label.new()
	_cycler_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_cycler_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cycler_label.clip_text = true
	cycler.add_child(_cycler_label)
	var next := _button("▶", "The next fleet")
	next.pressed.connect(func(): _cycle(0))
	cycler.add_child(next)
	var filters := HBoxContainer.new()
	filters.add_theme_constant_override("separation", 6)
	box.add_child(filters)
	_support = _toggle("SUPPORT", "Only transports, colony and outpost ships")
	_support.toggled.connect(func(on: bool): _set_filter("support" if on else ""))
	filters.add_child(_support)
	_combat = _toggle("COMBAT", "Only warships")
	_combat.toggled.connect(func(on: bool): _set_filter("combat" if on else ""))
	filters.add_child(_combat)
	# The ships.
	_empty = Label.new()
	_empty.theme_type_variation = &"Dim"
	_empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty.hide()
	box.add_child(_empty)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(_scroll)
	_grid = GridContainer.new()
	_grid.columns = COLUMNS
	_grid.add_theme_constant_override("h_separation", 4)
	_grid.add_theme_constant_override("v_separation", 4)
	_scroll.add_child(_grid)
	# The detail strip (one size whatever the ship).
	var detail_panel := PanelContainer.new()
	detail_panel.theme_type_variation = &"Row"
	detail_panel.custom_minimum_size.y = DETAIL_HEIGHT
	detail_panel.clip_contents = true
	box.add_child(detail_panel)
	_detail_panel = detail_panel
	# Owner's "Fleets Ship Info Block.png": scrolls inside its fixed height when a ship has more.
	var detail_scroll := ScrollContainer.new()
	detail_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	detail_panel.add_child(detail_scroll)
	_detail = VBoxContainer.new()
	_detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_detail.add_theme_constant_override("separation", 2)
	detail_scroll.add_child(_detail)
	_hint = Label.new()
	_hint.theme_type_variation = &"Dim"
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_hint)
	var orders := HBoxContainer.new()
	orders.add_theme_constant_override("separation", 8)
	box.add_child(orders)
	_all = _button("ALL", "Pick every ship (again: none)")
	_all.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_all.pressed.connect(_on_all)
	orders.add_child(_all)
	_relocate = _toggle("RELOCATE", "Click the star to relocate new ships from, then the star they go to (the same star twice cancels)")
	_relocate.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_relocate.toggled.connect(_set_relocating)
	orders.add_child(_relocate)
	_scrap = _button("SCRAP", "Scrap the picked ships")
	_scrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scrap.pressed.connect(func():
		var ships := selected_ships()
		if not ships.is_empty():
			command.emit({"verb": "scrap_ships", "ships": ships, "_reply_to": "_after_order"}))
	orders.add_child(_scrap)
	resized.connect(func():
		_fit_detail()
		if visible and not _closing and _rect.size.x > 0.0:
			if _tween == null or not _tween.is_running():
				preload("../themes.gd").move_x(self, _rect.end.x - size.x)
			width_changed.emit())


## Flies out into `area` with the fleet of `ship` (the first ship of a fleet; -1: the first of the
## player's).
func open_panel(area: Rect2, ship := -1) -> void:
	var width := _wanted_width(area)
	open_in(Rect2(area.end.x - width, area.position.y, width, area.size.y))
	if ship < 0:
		for f: Dictionary in fleets:
			if int(f.owner) == player:
				ship = int(f.ship)
				break
	if ship >= 0:
		_show(ship)
	else:
		_cycler_label.text = "No fleets"


func _wanted_width(area: Rect2) -> float:
	custom_minimum_size.x = 0.0
	var grid_width := COLUMNS * (TILE.x + 4.0) + 40.0 + 14.0 # the pane's padding, the scroll bar
	return minf(maxf(grid_width, get_combined_minimum_size().x), area.size.x - 16.0)


func panel_width() -> float:
	return _rect.end.x - rest_left()


## The fleet again; when its first ship is gone, the player's first fleet. On "No ... fleets", only
## a fleet the filter now shows replaces it.
func refresh() -> void:
	if fleet.is_empty():
		return
	if _empty.visible and filter != "":
		_cycle(0) # asks next_fleet only: the old fleet isn't drawn or marked while it answers
	else:
		command.emit({"verb": "query", "what": "fleet", "ship": int(fleet.ship), "_reply_to": "_after_reload"})


## The fleet of `ship` (its first ship).
func _show(ship: int) -> void:
	command.emit({"verb": "query", "what": "fleet", "ship": ship, "_reply_to": "show_fleet"})


func show_fleet(result: Dictionary) -> void:
	if not result.get("ok", false):
		return
	var same := not fleet.is_empty() and int(fleet.ship) == int(result.ship)
	var keep: Array = selected_ships() if same else []
	fleet = result
	_cycler_label.text = String(result.title)
	_cycler_label.tooltip_text = String(result.get("status", ""))
	_empty.hide()
	_fill_grid(keep)
	fleet_marked.emit(int(result.ship))
	_show_detail(keep[0] if not keep.is_empty() else _first_shown())
	# None of the filter's ships here: on to the next fleet that has some, else "No ... fleets".
	# `next_fleet` only answers a fleet with such ships, so this ends there.
	if filter != "" and _tiles.is_empty():
		_cycle(0)


## The first ship the grid shows (the filter's), or -1.
func _first_shown() -> int:
	for ship: Dictionary in fleet.get("ships", []):
		if _tiles.has(int(ship.id)):
			return int(ship.id)
	return -1


## A click on the galaxy's star: moves the picked ships there, sets a relocation, or shows the
## player's fleet at that star. False: nothing to do there.
func star_clicked(star: int) -> bool:
	if relocating:
		command.emit({"verb": "relocate_star", "star": star, "_reply_to": "_after_relocate"})
		return true
	var ships := selected_ships()
	if not ships.is_empty():
		command.emit({"verb": "move", "ships": ships, "star": star, "_reply_to": "_after_order"})
		return true
	for f: Dictionary in fleets:
		if int(f.owner) == player and int(f.get("star", -1)) == star:
			_show(int(f.ship))
			return true
	return false


## The side panels' common answer to a star click (frontend._on_star_clicked).
func select_star(star: int) -> bool:
	return star_clicked(star)


## The picked ships, in the fleet's order.
func selected_ships() -> Array:
	var out := []
	for ship: Dictionary in fleet.get("ships", []):
		var tile: Button = _tiles.get(int(ship.id))
		if tile != null and tile.button_pressed:
			out.append(int(ship.id))
	return out


## The route preview's answer for the hovered star (as the fleet box's status line).
func show_preview(result: Dictionary) -> void:
	if relocating:
		return
	if result.is_empty() or not result.get("ok", false):
		_hint.text = ""
		return
	_hint.text = String(result.get("text", result.get("status", "")))


func close() -> void:
	if visible and not _closing:
		fleet_marked.emit(-1)
	_set_relocating(false)
	super.close()


func dismiss() -> void:
	_set_relocating(false)
	super.dismiss()


# ---- The grid ----

func _fill_grid(keep: Array) -> void:
	for child in _grid.get_children():
		_grid.remove_child(child)
		child.queue_free()
	_tiles.clear()
	for ship: Dictionary in fleet.get("ships", []):
		if filter == "support" and not ship.get("support", false):
			continue
		if filter == "combat" and not ship.get("combat", false):
			continue
		var tile := Button.new()
		tile.toggle_mode = true
		tile.focus_mode = Control.FOCUS_NONE
		tile.custom_minimum_size = TILE
		tile.disabled = not ship.get("orderable", false)
		tile.tooltip_text = "%s (%s)" % [ship.name, ship.type]
		if ship.has("officer_level"):
			var star := preload("leader_star.gd")
			var eta := int(ship.get("officer_eta", 0))
			tile.tooltip_text += "\nLeader: " + star.describe(String(ship.get("officer_name", "")), int(ship.officer_level), eta)
			star.add_to(tile, 20.0, 4.0, int(ship.officer_level), eta > 0)
		tile.set_pressed_no_signal(int(ship.id) in keep)
		# As the fleet box's ships (owner, 2026-11-15): clear, blue when picked, no button face.
		for state in ["normal", "disabled", "focus"]:
			tile.add_theme_stylebox_override(state, _tile_style(false, false))
		tile.add_theme_stylebox_override("hover", _tile_style(false, true))
		tile.add_theme_stylebox_override("pressed", _tile_style(true, false))
		tile.add_theme_stylebox_override("hover_pressed", _tile_style(true, true))
		var lbx := "SHIPS.LBX@%d" % int(ship.palette) if ship.has("palette") else "SHIPS.LBX"
		ship_picture(tile, art, lbx, int(ship.picture))
		var id := int(ship.id)
		tile.mouse_entered.connect(func(): _show_detail(id))
		tile.gui_input.connect(func(event: InputEvent):
			var b := event as InputEventMouseButton
			if b != null and b.pressed and b.button_index == MOUSE_BUTTON_RIGHT:
				_open_card(id, tile)
				tile.accept_event())
		tile.toggled.connect(func(_on: bool): _on_pick())
		_grid.add_child(tile)
		_tiles[id] = tile
	_scrap.disabled = selected_ships().is_empty()
	_all.disabled = _tiles.is_empty()


func _on_pick() -> void:
	_scrap.disabled = selected_ships().is_empty()
	var picked := selected_ships()
	if not picked.is_empty():
		_show_detail(picked[0])


func _on_all() -> void:
	var any_off := false
	for id: int in _tiles:
		var tile: Button = _tiles[id]
		if not tile.disabled and not tile.button_pressed:
			any_off = true
	for id: int in _tiles:
		var tile: Button = _tiles[id]
		if not tile.disabled:
			tile.set_pressed_no_signal(any_off)
	_on_pick()


func _set_filter(kind: String) -> void:
	filter = kind
	_support.set_pressed_no_signal(kind == "support")
	_combat.set_pressed_no_signal(kind == "combat")
	Themes.glow(_support)
	Themes.glow(_combat)
	if _empty.visible and not fleet.is_empty():
		_show(int(fleet.ship)) # back from "No ... fleets": the fleet it was on, under this filter
		return
	_fill_grid(selected_ships())
	_detail_ship = -1
	_show_detail(_first_shown())
	# A fleet with none of them: on to the next that has some, as the Fleets screen did.
	if _tiles.is_empty() and filter != "" and not fleet.is_empty():
		_cycle(0)


## No fleet of the player's has a ship the filter shows.
func _show_none() -> void:
	_clear(_grid)
	_tiles.clear()
	_show_detail(-1)
	_empty.text = "No %s fleets" % filter
	_empty.show()
	_cycler_label.text = ""
	_cycler_label.tooltip_text = ""
	fleet_marked.emit(-1)
	_all.disabled = true
	_scrap.disabled = true


func _cycle(dir: int) -> void:
	if fleet.is_empty():
		return
	command.emit({"verb": "query", "what": "next_fleet", "fleet": int(fleet.ship), "dir": dir, "filter": filter, "_reply_to": "_after_cycle"})


## The next fleet the filter shows; with none, the panel says so.
func _after_cycle(result: Dictionary) -> void:
	if not result.get("ok", false):
		return
	if int(result.ship) >= 0:
		_show(int(result.ship))
	elif filter != "":
		_show_none()


## After a move or a scrap: the fleet again (its first ship may have changed: the first of the
## player's fleets then).
func _after_order(_result: Dictionary) -> void:
	if fleet.is_empty():
		return
	var ship := int(fleet.ship)
	fleet = {}
	command.emit({"verb": "query", "what": "fleet", "ship": ship, "_reply_to": "_after_reload"})


func _after_reload(result: Dictionary) -> void:
	if result.get("ok", false):
		show_fleet(result)
	else:
		open_panel(_area_for_reopen())


func _area_for_reopen() -> Rect2:
	return Rect2(0.0, _rect.position.y, _rect.end.x, _rect.size.y)


# ---- Relocation ----

func _set_relocating(on: bool) -> void:
	if relocating and not on:
		command.emit({"verb": "relocate_reset"})
	relocating = on
	if _relocate != null:
		_relocate.set_pressed_no_signal(on)
		Themes.glow(_relocate)
	if _hint != null:
		_hint.text = "Click the star to relocate new ships from" if on else ""
	Input.set_default_cursor_shape(Input.CURSOR_CROSS if on else Input.CURSOR_ARROW)


func _after_relocate(result: Dictionary) -> void:
	if not result.get("ok", false):
		return
	if int(result.from) >= 0:
		_hint.text = "Now click the star its new ships go to (the same star cancels)"
	elif result.get("set", false):
		_hint.text = "Relocation set" if int(result.relocation) >= 0 else "Relocation cancelled"
	else:
		_hint.text = "Click the star to relocate new ships from"


# ---- The detail strip ----

func _show_detail(ship: int) -> void:
	if ship < 0:
		_clear(_detail)
		_detail_ship = -1
		return
	if ship == _detail_ship:
		return
	_detail_ship = ship
	command.emit({"verb": "query", "what": "ship_detail", "ship": ship, "_reply_to": "_on_detail"})


## The ship's block (owner's "Fleets Ship Info Block.png"): the name, crew and shield across the
## top, the beam and missile values under them, then Weapons and Specials side by side.
func _on_detail(result: Dictionary) -> void:
	if not result.get("ok", false) or int(result.ship) != _detail_ship:
		return
	_clear(_detail)
	if result.has("card"):
		# The battle scan's look, a little smaller (owner 2026-11-23).
		_detail.add_child(_ship_card(result, CARD_SCALE))
		return
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 14)
	_detail.add_child(top)
	_whole(_line(top, String(result.name), &"Name"))
	if result.has("help"): # colony, outpost and transport ships: their help text
		var help := _line(_detail, String(result.help), &"Dim")
		help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		help.clip_text = false
		return
	var crew := _line(top, String(result.crew), &"Dim")
	crew.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_whole(_line(top, String(result.shield), &"Dim"))
	var stats := HBoxContainer.new()
	stats.add_theme_constant_override("separation", 14)
	_detail.add_child(stats)
	_whole(_line(stats, "%s %+d" % [String(result.attack_label).strip_edges(), int(result.attack)], &"Dim"))
	_whole(_line(stats, "%s %+d" % [String(result.defense_label).strip_edges(), int(result.defense)], &"Dim"))
	_whole(_line(stats, "Missile DCV: %+d" % int(result.get("missile_defense", 0)), &"Dim"))
	if result.has("officer"):
		var officer := _line(stats, String(result.officer.name), &"Dim")
		officer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		officer.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		officer.tooltip_text = "The ship's officer"
		officer.mouse_filter = Control.MOUSE_FILTER_PASS
	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 14)
	_detail.add_child(columns)
	var design: Dictionary = result.get("design", {})
	for pair in [["Weapons", design.get("weapons", [])], ["Specials", design.get("specials", [])]]:
		var column := VBoxContainer.new()
		column.add_theme_constant_override("separation", 0)
		column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		column.size_flags_stretch_ratio = 1.0
		columns.add_child(column)
		_line(column, String(pair[0]), &"Name")
		var items: Array = pair[1]
		for item: Dictionary in items:
			var line := _line(column, String(item.text), &"Dim")
			line.tooltip_text = String(item.text)
			line.mouse_filter = Control.MOUSE_FILTER_PASS
		if items.is_empty():
			_line(column, "None", &"Dim")


## The strip as tall as SIZED_FOR's card, at most half the panel.
func _fit_detail() -> void:
	if _detail_panel == null or not is_inside_tree() or size.y <= 0.0:
		return
	if _sized_for_height <= 0.0:
		var card := preload("ship_card.gd").new()
		card.scale_factor = CARD_SCALE
		_detail.add_child(card)
		card.show_card(SIZED_FOR, "Sized For")
		_sized_for_height = card.get_combined_minimum_size().y + _detail_panel.get_theme_stylebox("panel").get_minimum_size().y
		_detail.remove_child(card)
		card.free()
	var height := clampf(_sized_for_height, DETAIL_HEIGHT, maxf(DETAIL_HEIGHT, size.y * 0.5))
	if absf(_detail_panel.custom_minimum_size.y - height) > 0.5: # only a real change (no resize loop)
		_detail_panel.custom_minimum_size.y = height


func _ship_card(result: Dictionary, scale: float) -> Control:
	var card := preload("ship_card.gd").new()
	card.scale_factor = scale
	card.art = art
	card.help_requested.connect(func(topic: int, at: Control): help_requested.emit(topic, at))
	card.show_card(result.card, String(result.name))
	return card


var _card_at: Control


## A right click on a ship: its card beside it (owner 2026-11-23).
func _open_card(ship: int, at: Control) -> void:
	_card_at = at
	command.emit({"verb": "query", "what": "ship_detail", "ship": ship, "_reply_to": "_on_card"})


func _on_card(result: Dictionary) -> void:
	if not result.get("ok", false) or not is_instance_valid(_card_at) or not _card_at.is_visible_in_tree():
		return
	if not result.has("card"):
		preload("info_popup.gd").open(self, _card_at, String(result.get("name", "")), String(result.get("help", "")))
		return
	var card := _ship_card(result, 0.9)
	card.custom_minimum_size.x = 460
	preload("info_popup.gd").open_content(self, _card_at.get_global_rect(), "", card)


## A label shown whole (a row's fixed parts: a trimmed label has no width of its own in a row).
func _whole(label: Label) -> Label:
	label.clip_text = false
	label.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	return label


func _line(holder: Control, text: String, variation: StringName) -> Label:
	var label := Label.new()
	label.theme_type_variation = variation
	label.text = text
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.add_theme_font_size_override("font_size", 13 if variation == &"Dim" else 15)
	holder.add_child(label)
	return label


# ---- Helpers ----

static var _tile_styles := {}


## A ship tile's look, the fleet box's (fleet_panel.tscn "selected_ship"): picked a blue fill with a
## light edge, otherwise clear with a faint edge (lighter under the pointer).
static func _tile_style(picked: bool, hovered: bool) -> StyleBox:
	var key := "%s%s" % [picked, hovered]
	if not _tile_styles.has(key):
		var style := StyleBoxFlat.new()
		style.set_border_width_all(2)
		if picked:
			style.bg_color = Color(0.1, 0.25, 0.75, 0.9)
			style.border_color = Color(0.55, 0.75, 1, 1) if not hovered else Color(0.8, 0.9, 1, 1)
		else:
			style.bg_color = Color(0, 0, 0, 0.0)
			style.border_color = Color(0.55, 0.75, 1, 0.55) if hovered else Color(1, 1, 1, 0.08)
		_tile_styles[key] = style
	return _tile_styles[key]


func _button(text: String, tip: String) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size.y = 32
	return b


func _toggle(text: String, tip: String) -> Button:
	var b := _button(text, tip)
	b.toggle_mode = true
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Themes.glowing(b)
	return b


func _clear(holder: Control) -> void:
	for child in holder.get_children():
		holder.remove_child(child)
		child.queue_free()


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if relocating and key and key.pressed and key.keycode == KEY_ESCAPE:
		_set_relocating(false) # Esc leaves the relocation mode first
		get_viewport().set_input_as_handled()
		return
	super._unhandled_key_input(event)


## A ship's picture on its tile: the whole sprite frame at one scale, so a Frigate is small and a
## Titan fills the tile, as in the fleet box (fleet_panel.gd).
static func ship_picture(tile: Control, art_service: Node, lbx: String, entry: int) -> void:
	var picture: TextureRect = preload("sprite_rect.gd").new()
	picture.name = "Picture"
	picture.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	picture.offset_left = 4
	picture.offset_top = 4
	picture.offset_right = -4
	picture.offset_bottom = -4
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	picture.set("whole_frame", true)
	if art_service != null:
		picture.bind(art_service)
	picture.show_sprite(lbx, entry)
	tile.add_child(picture)
	tile.move_child(picture, 0) # under a leader's star or portrait
