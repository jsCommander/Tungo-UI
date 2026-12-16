@tool
class_name KitSection extends PanelContainer

# --- Exports ---

@export var caption: String = "":
	set(value):
		caption = value
		if is_node_ready():
			_update_insets()
@export var content_padding: Vector4 = Vector4(0, 0, 0, 0):
	set(value):
		content_padding = value
		if is_node_ready():
			_update_insets()

# --- Lifecycle ---

func _ready() -> void:
	_update_insets()
	resized.connect(queue_redraw)
	theme_changed.connect(queue_redraw)


func _draw() -> void:
	if not caption.is_empty():
		draw_string(get_theme_font("font", "KitHeading"), Vector2(content_padding.x, content_padding.y + 22), caption, HORIZONTAL_ALIGNMENT_LEFT, size.x, get_theme_font_size("font_size", "KitHeading"), get_theme_color("font_color", "Label"))


# --- Private ---

func _update_insets() -> void:
	var panel: StyleBox = get_theme_stylebox("panel").duplicate() as StyleBox
	panel.content_margin_left = content_padding.x
	panel.content_margin_top = content_padding.y + (32.0 if not caption.is_empty() else 0.0)
	panel.content_margin_right = content_padding.z
	panel.content_margin_bottom = content_padding.w
	add_theme_stylebox_override("panel", panel)
	queue_redraw()
