@tool
class_name KitSwitch extends Button

# --- Constants ---

const TRACK_SIZE: Vector2 = Vector2(58, 28)
const THUMB_SIZE: Vector2 = Vector2(24, 22)
const INSET: float = 3.0

# --- Lifecycle ---

func _ready() -> void:
	toggled.connect(_on_toggled)


func _draw() -> void:
	var track_x: float = (size.x - TRACK_SIZE.x) * 0.5 if text.is_empty() else size.x - TRACK_SIZE.x - INSET
	var origin: Vector2 = Vector2(track_x, (size.y - TRACK_SIZE.y) * 0.5).round()
	var track: Rect2 = Rect2(origin, TRACK_SIZE)
	var thumb_x: float = TRACK_SIZE.x - THUMB_SIZE.x - INSET if button_pressed else INSET
	var thumb: Rect2 = Rect2(origin + Vector2(thumb_x, INSET), THUMB_SIZE)
	var active: bool = button_pressed and not disabled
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
