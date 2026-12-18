@tool
class_name KitControlSize extends Control

# --- Enums ---

enum Size { SMALL, MEDIUM, LARGE }

# --- Constants ---

const HEIGHTS: Array[float] = [36.0, 44.0, 56.0]

# --- Exports ---

@export var control_size: Size = Size.MEDIUM:
	set(value):
		control_size = value
		_update_minimum_size()
@export var square: bool = false:
	set(value):
		square = value
		_update_minimum_size()
@export var emphasize_press_sound: bool = false

# --- Lifecycle ---

func _ready() -> void:
	_update_minimum_size()
	var control: Control = self
	var button: BaseButton = control as BaseButton
	if button != null and not Engine.is_editor_hint():
		button.pressed.connect(_on_press_sound)

# --- Handlers ---

func _on_press_sound() -> void:
	if emphasize_press_sound:
		SB.sfx_play_requested.emit(Constants.Sfx.POWER_BUTTON, 0.02, 0.55)
	else:
		SB.sfx_play_requested.emit(Constants.Sfx.BUTTON, 0.03, 0.26)

# --- Public ---

static func present_icon_action(button: Button, compact: bool) -> void:
	button.text = "" if compact else button.accessibility_name
	button.theme_type_variation = &"KitIconButton" if compact else &"KitLabeledIconButton"
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER if compact else HORIZONTAL_ALIGNMENT_LEFT
	button.expand_icon = compact
	button.tooltip_text = button.accessibility_name if compact else ""

# --- Private ---

func _update_minimum_size() -> void:
	var height: float = HEIGHTS[control_size]
	custom_minimum_size.y = height
	if square:
		custom_minimum_size.x = height
