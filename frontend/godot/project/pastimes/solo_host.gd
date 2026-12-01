extends Control
## A pastime on its own, full screen (WP6.10: the shmup from the title screen, owner 2026-11-30).
## A 4:3 area in the middle holds the pastime, with the same pause rules as the wait screen: the
## pointer leaving the area (or what the pastime says counts as leaving) or the window pauses it.
## The pastime's pastime_quit signal (Esc while paused) closes the host. For now it opens only from
## the command line (`--play-shmup`); where it sits on the title is the owner's call.

signal closed

var art: Node
var pastime: Control
var _area: Control
var _pointer_in := false


## Makes the pastime `script_path` and shows it. `snapshot` as pastime_setup takes it.
func open(script_path: String, art_service: Node, snapshot := {}) -> void:
	art = art_service
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var shade := ColorRect.new()
	shade.color = Color(0.01, 0.01, 0.02)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(shade)
	_area = Control.new()
	_area.name = "Area"
	add_child(_area)
	pastime = load(script_path).new()
	pastime.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_area.add_child(pastime)
	if pastime.has_method("pastime_setup"):
		pastime.pastime_setup(art, snapshot)
	if pastime.has_signal("pastime_quit"):
		pastime.pastime_quit.connect(close)
	get_window().mouse_exited.connect(_pause)
	get_window().focus_exited.connect(_pause)
	resized.connect(_fit)
	_fit()
	pastime.grab_focus()


func close() -> void:
	if get_window().mouse_exited.is_connected(_pause):
		get_window().mouse_exited.disconnect(_pause)
		get_window().focus_exited.disconnect(_pause)
	closed.emit()
	queue_free()


func _fit() -> void:
	var a := Vector2(size.x, size.x * 0.75)
	if a.y > size.y:
		a = Vector2(size.y * 4.0 / 3.0, size.y)
	_area.position = (size - a) * 0.5
	_area.size = a


func _pause() -> void:
	if pastime and pastime.has_method("pastime_pause"):
		pastime.pastime_pause()


func _process(_delta: float) -> void:
	if pastime == null:
		return
	var point := get_global_mouse_position()
	var inside := _area.get_global_rect().has_point(point)
	if pastime.has_method("pastime_holds_pointer"):
		inside = pastime.pastime_holds_pointer(point)
	if _pointer_in and not inside:
		_pause()
	_pointer_in = inside
