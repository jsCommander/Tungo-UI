class_name KitTouchHint extends PanelContainer

# --- Constants ---

const HOLD_MS: int = 500
const RELEASE_MS: int = 2400
const DRAG_LIMIT: float = 10.0
const GAP: float = 32.0

# --- State ---

var _source: KitHintLabel
var _origin: Vector2
var _deadline: int = 0

# --- Lifecycle ---

func _ready() -> void:
	mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_DISABLED
	get_viewport().size_changed.connect(_clear)
	_clear()


func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		if event.pressed or event.canceled or not visible:
			_clear()
		else:
			_deadline = Time.get_ticks_msec() + RELEASE_MS
	elif event is InputEventScreenDrag and event.position.distance_to(_origin) > DRAG_LIMIT:
		_clear()
	elif event is InputEventKey and event.pressed:
		_clear()


func _process(_delta: float) -> void:
	if not is_instance_valid(_source) or not _source.is_visible_in_tree() or _source.get_mouse_filter_with_override() == Control.MOUSE_FILTER_IGNORE \
			or not _source.get_global_rect().grow(DRAG_LIMIT).has_point(_origin):
		_clear()
	elif _deadline > 0 and Time.get_ticks_msec() >= _deadline:
		if visible:
			_clear()
		else:
			_show_hint()

# --- Public ---

func begin(source: KitHintLabel, origin: Vector2) -> void:
	_clear()
	_source = source
	_origin = origin
	_deadline = Time.get_ticks_msec() + HOLD_MS
	set_process_input(true)
	set_process(true)

# --- Private ---

func _show_hint() -> void:
	_deadline = 0
	add_child(_source.make_content(_source.tooltip_text))
	reset_size()
	var bounds: Rect2 = get_viewport_rect().grow(-8.0)
	var y: float = _origin.y - size.y - GAP
	if y < bounds.position.y:
		y = _origin.y + GAP
	position = Vector2(
		clampf(_origin.x - size.x * 0.5, bounds.position.x, bounds.end.x - size.x),
		clampf(y, bounds.position.y, bounds.end.y - size.y))
	show()


func _clear() -> void:
	set_process_input(false)
	set_process(false)
	hide()
	_source = null
	for content: Node in get_children():
		remove_child(content)
		content.queue_free()
