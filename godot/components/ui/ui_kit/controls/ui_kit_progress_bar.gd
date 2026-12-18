class_name KitProgressBar extends PanelContainer

# --- @onready ---

@onready var bar: ProgressBar = %Bar
@onready var caption: Label = %Caption

# --- Public ---

func present(percent: float, description: String) -> void:
	bar.value = percent
	caption.text = description
	bar.accessibility_name = description
