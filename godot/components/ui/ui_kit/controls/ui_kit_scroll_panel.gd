class_name KitScrollPanel extends PanelContainer

# --- Exports ---

@export var content: Control

# --- @onready ---

@onready var viewport: ScrollContainer = %Viewport

# --- Lifecycle ---

func _ready() -> void:
	viewport.get_v_scroll_bar().theme_type_variation = &"KitPanelScrollbar"
	if content != null:
		content.reparent(viewport, false)
