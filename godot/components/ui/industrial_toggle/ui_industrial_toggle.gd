extends CheckButton

# --- Lifecycle ---

func _draw() -> void:
	var track: Rect2 = Rect2(Vector2(size.x - 62, (size.y - 28) / 2.0), Vector2(58, 28))
	draw_style_box(get_theme_stylebox("switch_track", "Industrial"), track)
	var thumb: Rect2 = Rect2(track.position + Vector2(29 if button_pressed else 3, 3), Vector2(26, 22))
	draw_style_box(get_theme_stylebox("switch_on" if button_pressed else "switch_off", "Industrial"), thumb)
	var color: Color = get_theme_color("steel", "Industrial")
	for offset: int in [9, 13, 17]:
		draw_line(thumb.position + Vector2(offset, 6), thumb.position + Vector2(offset, 16), color, 1.0)
