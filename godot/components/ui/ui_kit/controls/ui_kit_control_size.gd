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

# --- Lifecycle ---

func _ready() -> void:
	_update_minimum_size()

# --- Private ---

func _update_minimum_size() -> void:
	var height: float = HEIGHTS[control_size]
	custom_minimum_size.y = height
	if square:
		custom_minimum_size.x = height
