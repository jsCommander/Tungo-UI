@tool
class_name IndustrialPanel extends PanelContainer

# --- Exports ---

@export var caption: String = "":
	set(value):
		caption = value
		if is_node_ready():
			_update_padding()
		queue_redraw()
@export var content_padding: Vector4 = Vector4(16, 16, 16, 16):
	set(value):
		content_padding = value
		if is_node_ready():
			_update_padding()
@export var highlighted: bool = false:
	set(value):
		highlighted = value
		queue_redraw()

# --- State ---

var _layout_style: StyleBoxEmpty = StyleBoxEmpty.new()

# --- Lifecycle ---

func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_PASS


func _ready() -> void:
	add_theme_stylebox_override("panel", _layout_style)
	_update_padding()
	resized.connect(queue_redraw)
	theme_changed.connect(queue_redraw)


func _draw() -> void:
	draw_style_box(get_theme_stylebox("surface", "Industrial"), Rect2(Vector2.ZERO, size))
	if not caption.is_empty():
		var header: Rect2 = Rect2(8, 8, size.x - 16, 42)
		draw_style_box(get_theme_stylebox("header", "Industrial"), header)
		var font: Font = get_theme_font("font", "SectionHeading")
		var font_size: int = get_theme_font_size("font_size", "SectionHeading")
		draw_string(font, Vector2(16, 34), caption, HORIZONTAL_ALIGNMENT_CENTER, size.x - 32, font_size, get_theme_color("text", "App"))
	if highlighted:
		draw_rect(Rect2(6, 12, 3, maxf(size.y - 24, 0)), get_theme_color("selection", "Industrial"))

# --- Private ---

func _update_padding() -> void:
	_layout_style.content_margin_left = content_padding.x
	_layout_style.content_margin_top = content_padding.y + (44.0 if not caption.is_empty() else 0.0)
	_layout_style.content_margin_right = content_padding.z
	_layout_style.content_margin_bottom = content_padding.w
