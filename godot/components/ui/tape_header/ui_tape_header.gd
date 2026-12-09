@tool
class_name TapeHeader extends MarginContainer

# --- @onready ---

@onready var title_label: Label = %Title
@onready var brand_space: CenterContainer = %BrandSpace
@onready var left_wing: Control = %LeftWing
@onready var right_wing: Control = %RightWing

# --- Lifecycle ---

func _ready() -> void:
	resized.connect(_on_resized)
	theme_changed.connect(queue_redraw)
	brand_space.resized.connect(queue_redraw)
	left_wing.resized.connect(queue_redraw)
	right_wing.resized.connect(queue_redraw)
	_on_resized()


func _draw() -> void:
	if not is_instance_valid(left_wing):
		return
	var steel: Color = get_theme_color("steel", "Industrial")
	var inset: Color = get_theme_color("slot", "Industrial")
	for wing: Control in [left_wing, right_wing]:
		var start: float = wing.global_position.x - global_position.x + 8.0
		var end: float = wing.get_global_rect().end.x - global_position.x - 8.0
		if end - start >= 20.0:
			for index: int in 5:
				var y: float = size.y / 2.0 - 12 + index * 6
				draw_line(Vector2(start, y), Vector2(end, y), inset, 3.0, true)
				draw_line(Vector2(start, y + 2), Vector2(end, y + 2), Color(steel, 0.35), 1.0, true)

# --- Handlers ---

func _on_resized() -> void:
	if not is_instance_valid(brand_space):
		return
	var compact: bool = size.x < 560.0
	brand_space.custom_minimum_size.x = 128.0 if compact else 240.0
	title_label.add_theme_font_size_override("font_size", 26 if compact else 32)
	queue_redraw()
