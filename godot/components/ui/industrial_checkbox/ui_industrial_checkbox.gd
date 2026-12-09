extends CheckBox

# --- Lifecycle ---

func _draw() -> void:
	var box: Rect2 = Rect2((size - Vector2(28, 28)) * 0.5, Vector2(28, 28))
	draw_style_box(get_theme_stylebox("switch_on" if button_pressed else "switch_off", "Industrial"), box)
	if button_pressed:
		var color: Color = Color("242b31")
		draw_polyline(PackedVector2Array([box.position + Vector2(7, 14), box.position + Vector2(12, 19), box.position + Vector2(21, 9)]), color, 3.0, true)
