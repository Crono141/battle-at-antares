extends RefCounted
## WP6.14 (owner, 2026-12-04): a player's section where a human is picked (the hotseat switch, a
## loaded network game's empires): the race's button on top, below it the leader's portrait and the
## banner side by side. The views put a divider between sections and scroll when they don't fit.
## Art: the race select screen's portrait (RACESEL.LBX 15 + race, 290x322, HD at most 2x as the
## races panel has it) and the banner screen's banner (RACESEL.LBX 0x22 + race * 8 + colour, 84x94,
## racesel.cpp Flag_Screen), the original's pictures for the same things.

const SpriteRect := preload("sprite_rect.gd")
const PICTURE_HEIGHT := 132.0
const DIMMED := Color(0.45, 0.45, 0.45)


## `p`: the row (race_id, color); `label`: the button's text; `pick`: called on a press of the
## button or of either picture, only when `enabled`.
static func build(art: Node, p: Dictionary, label: String, colour: Color, enabled: bool, pick: Callable) -> VBoxContainer:
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", 8)
	var button := Button.new()
	button.text = label
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(340, 38)
	button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	button.disabled = not enabled
	button.add_theme_color_override("font_color", colour)
	button.add_theme_color_override("font_hover_color", colour.lightened(0.3))
	button.add_theme_color_override("font_disabled_color", colour.darkened(0.45))
	button.pressed.connect(pick)
	section.add_child(button)
	var race := int(p.get("race_id", -1))
	if race < 0:
		return section
	var color := clampi(int(p.get("color", 0)), 0, 7)
	var pictures := HBoxContainer.new()
	pictures.alignment = BoxContainer.ALIGNMENT_CENTER
	pictures.add_theme_constant_override("separation", 18)
	section.add_child(pictures)
	pictures.add_child(_picture(art, "RACESEL.LBX:2", 0x0F + race, 290.0 / 322.0, enabled, pick))
	pictures.add_child(_picture(art, "RACESEL.LBX", 0x22 + race * 8 + color, 84.0 / 94.0, enabled, pick))
	return section


static func _picture(art: Node, lbx: String, entry: int, aspect: float, enabled: bool, pick: Callable) -> TextureRect:
	var rect: TextureRect = SpriteRect.new()
	rect.custom_minimum_size = Vector2(PICTURE_HEIGHT * aspect, PICTURE_HEIGHT)
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	rect.bind(art)
	rect.show_sprite(lbx, entry)
	if enabled:
		rect.mouse_filter = Control.MOUSE_FILTER_STOP
		rect.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		rect.gui_input.connect(func(event: InputEvent):
			var press := event as InputEventMouseButton
			if press != null and press.pressed and press.button_index == MOUSE_BUTTON_LEFT:
				pick.call())
	else:
		rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rect.modulate = DIMMED
	return rect


## Fills `box` with the sections, a divider between each two.
static func fill(box: VBoxContainer, sections: Array) -> void:
	for child in box.get_children():
		box.remove_child(child)
		child.queue_free()
	for i in sections.size():
		if i > 0:
			box.add_child(HSeparator.new())
		box.add_child(sections[i])


## The list's scroll height: all of it when it fits in `room`, else `room` (it scrolls).
static func fit_scroll(scroll: ScrollContainer, box: VBoxContainer, room: float) -> void:
	var wanted := box.get_combined_minimum_size().y
	scroll.custom_minimum_size = Vector2(box.get_combined_minimum_size().x + 16, minf(wanted, maxf(room, 200.0)))
