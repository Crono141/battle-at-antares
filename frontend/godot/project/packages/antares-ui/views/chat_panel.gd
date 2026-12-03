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
	# Only a see-through flat pane (Glass, the default): a textured one (Chrome's metal) keeps its
	# own look.
	if style is StyleBoxFlat and (style as StyleBoxFlat).bg_color.a < 0.97:
		var flat := (style as StyleBoxFlat).duplicate() as StyleBoxFlat
		var c := flat.bg_color
		flat.bg_color = Color(c.r * c.a, c.g * c.a, c.b * c.a, 1.0) if c.a > 0.0 else Color(0.05, 0.06, 0.08, 1.0)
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
