@tool
class_name KitSwitch extends Button

# --- Constants ---

const TRACK_SIZE: Vector2 = Vector2(58, 28)
const THUMB_SIZE: Vector2 = Vector2(24, 22)
const INSET: float = 3.0
const TRAVEL: float = TRACK_SIZE.x - THUMB_SIZE.x - 2.0 * INSET
const DRAG_THRESHOLD: float = 8.0

# --- State ---

var _tracking: bool = false
var _dragging: bool = false
var _start: Vector2
var _initial_offset: float
var _offset: float

# --- Lifecycle ---

func _ready() -> void:
	toggled.connect(_on_toggled)
	visibility_changed.connect(_cancel_drag)
	get_window().focus_exited.connect(_cancel_drag)


func _gui_input(event: InputEvent) -> void:
	# The emulated mouse drives both gestures. Button would also toggle on touch.
	if event is InputEventScreenTouch and (Input.emulate_mouse_from_touch or Input.emulate_touch_from_mouse):
		accept_event()
		return
	if disabled:
		_cancel_drag()
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_tracking = true
			_dragging = false
			_start = event.position
			_initial_offset = TRAVEL if button_pressed else 0.0
			_offset = _initial_offset
			accept_event()
		elif _tracking:
			accept_event()
			var target: bool = not button_pressed
			if _dragging:
				target = _initial_offset + event.position.x - _start.x >= TRAVEL * 0.5
			elif not Rect2(Vector2.ZERO, size).has_point(event.position):
				target = button_pressed
			_cancel_drag()
			if not event.canceled and target != button_pressed:
				button_pressed = target
				pressed.emit()
	elif _tracking and event is InputEventMouseMotion:
		var delta: Vector2 = event.position - _start
		if not _dragging and absf(delta.y) > maxf(DRAG_THRESHOLD, absf(delta.x)):
			_cancel_drag()
		else:
			# Preview from the first pixel, but keep small pointer movements a click.
			_dragging = _dragging or absf(delta.x) >= DRAG_THRESHOLD
			_offset = clampf(_initial_offset + delta.x, 0.0, TRAVEL)
			queue_redraw()
			accept_event()


func _draw() -> void:
	var track_x: float = (size.x - TRACK_SIZE.x) * 0.5 if text.is_empty() else size.x - TRACK_SIZE.x - INSET
	var origin: Vector2 = Vector2(track_x, (size.y - TRACK_SIZE.y) * 0.5).round()
	var track: Rect2 = Rect2(origin, TRACK_SIZE)
	var thumb_x: float = INSET + (_offset if _tracking else (TRAVEL if button_pressed else 0.0))
	var thumb: Rect2 = Rect2(origin + Vector2(thumb_x, INSET), THUMB_SIZE)
	var active: bool = _offset >= TRAVEL * 0.5 if _dragging else button_pressed
	draw_style_box(get_theme_stylebox("track_on" if active else "track_off"), track)
	draw_style_box(get_theme_stylebox("thumb_on" if active else "thumb_off"), thumb)


# --- Handlers ---

func _on_toggled(enabled: bool) -> void:
	queue_redraw()
	if not Engine.is_editor_hint():
		var effect: Constants.Sfx = Constants.Sfx.SWITCH_ON if enabled else Constants.Sfx.SWITCH_OFF
		# Apply a change to the audio preference before asking it to play feedback.
		var request: Callable = SB.sfx_play_requested.emit.bind(effect, 0.02, 0.40)
		request.call_deferred()


# --- Private ---

func _cancel_drag() -> void:
	_tracking = false
	_dragging = false
	queue_redraw()
