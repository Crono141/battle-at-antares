extends Control
## The network setup's waits (WP6.8, D32): the legacy status screens (initializing, joining, the
## galaxy being generated, the game being received, the other players choosing their races) and
## the host's waiting-for-joiners screen with START NET GAME, as one native view. The game posts a
## "net_setup" snapshot while it waits (native.cpp Net_Setup_Tick); when the snapshots stop the
## wait is over and the view hides itself.

signal command(dict: Dictionary)
signal closed

var art: Node

var state := {}
var _panel: PanelContainer
var _title: Label
var _text: Label
var _start: Button
var _since := 0.0 # seconds since the last snapshot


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
	var game_name := String(st.get("game", ""))
	_title.text = "NETWORK GAME" + (": " + game_name if game_name != "" else "")
	_text.text = String(st.get("text", ""))
	_start.visible = bool(st.get("start", false))
	_fit.call_deferred()


func _process(delta: float) -> void:
	if not visible:
		return
	_since += delta
	if _since > 1.5: # the legacy loop is over: the next screen takes it from here
		close()


func _fit() -> void:
	_panel.reset_size()
	_panel.position = (size - _panel.size) * 0.5


func close() -> void:
	if not visible:
		return
	hide()
	state = {}
	closed.emit()
