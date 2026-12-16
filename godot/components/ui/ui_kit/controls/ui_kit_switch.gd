@tool
class_name KitSwitch extends Button

# --- Lifecycle ---

func _ready() -> void:
	toggled.connect(_on_toggled)


func _draw() -> void:
	var position: Vector2 = Vector2(size.x - 56.0, (size.y - 26.0) * 0.5)
	var track: Rect2 = Rect2(position, Vector2(53, 26))
	draw_rect(track, Color("30383e"))
	draw_rect(track.grow(-1), Color("252e34"))
	draw_rect(track, Color("50595d"), false)
	var thumb: Rect2 = Rect2(position + Vector2(27 if button_pressed else 3, 3), Vector2(23, 20))
	var top: Color = Color("e0f7ff") if button_pressed else Color("f5f7f8")
	var face: Color = Color("78d0f8") if button_pressed else Color("bcc8ce")
	if button_pressed:
		if has_theme_color("thumb_active"):
			face = get_theme_color("thumb_active")
			top = get_theme_color("thumb_highlight")
		draw_rect(thumb.grow(1), face.darkened(0.25))
	draw_rect(thumb, face)
	draw_line(thumb.position, Vector2(thumb.end.x, thumb.position.y), top, 2.0)


# --- Handlers ---

func _on_toggled(_enabled: bool) -> void:
	queue_redraw()
