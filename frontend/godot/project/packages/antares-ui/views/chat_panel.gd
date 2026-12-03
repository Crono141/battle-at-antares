extends PanelContainer
## The network game's chat on the galaxy (play-test 2026-11-29, owner): drops down from the bar's
## CHAT button. WP6.13: the shared chat control (chat_box.gd: the global channel and the
## conversations, as tabs). Other native players see a line at once; legacy players on their
## next-turn wait. Beside a diplomacy meeting it shows the leaders' conversation (frontend).

signal command(dict: Dictionary)
signal closed

const ChatBox := preload("chat_box.gd")

var box: VBoxContainer
var _line: LineEdit # the box's (the smokes check its focus)


func _ready() -> void:
	theme_type_variation = &"Pane"
	mouse_filter = Control.MOUSE_FILTER_STOP
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 8)
	add_child(outer)
	var title := Label.new()
	title.text = "CHAT"
	title.theme_type_variation = &"Name"
	outer.add_child(title)
	box = ChatBox.new()
	box.command.connect(func(d: Dictionary): command.emit(d))
	outer.add_child(box)
	_line = box._line
	hide()


## The "chat" snapshot (lines, conversations, humans, me).
func show_chat(st: Dictionary) -> void:
	box.set_state(st)


## Beside a meeting nothing is behind it to read through (owner 2026-12-03 shot: the to-do list
## showed through): the pane's own style, made opaque.
func make_opaque() -> void:
	var style := get_theme_stylebox("panel", &"Pane")
	var flat: StyleBoxFlat
	if style is StyleBoxFlat:
		flat = (style as StyleBoxFlat).duplicate() as StyleBoxFlat
	else:
		flat = StyleBoxFlat.new() # a textured pane (Chrome): a solid one with its margins
		flat.border_color = Color(0.45, 0.5, 0.55)
		flat.set_border_width_all(2)
		for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
			flat.set_content_margin(side, style.get_content_margin(side) if style != null else 16.0)
	flat.bg_color = Color(0.05, 0.06, 0.08, 1.0) if flat.bg_color.a < 0.9 else Color(flat.bg_color, 1.0)
	add_theme_stylebox_override("panel", flat)


## Older callers: the lines alone.
func show_log(lines: Array) -> void:
	box.set_lines(lines)


func open_at(at: Vector2) -> void:
	position = at
	show()
	move_to_front()
	box.focus_line()


func close() -> void:
	if not visible:
		return
	hide()
	closed.emit()


func _send() -> void:
	box.send()
