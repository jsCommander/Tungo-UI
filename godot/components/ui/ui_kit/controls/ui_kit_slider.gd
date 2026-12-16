@tool
extends HSlider

# --- Lifecycle ---

func _draw() -> void:
	const TICKS: int = 40
	var available: float = size.x - 16.0
	var bottom: float = size.y - 4.0
	for index: int in range(TICKS + 1):
		var x: float = 8.0 + available * float(index) / TICKS
		var height: float = 6.0 if index % 4 == 0 else 3.0
		draw_line(Vector2(x, bottom - height), Vector2(x, bottom), Color("75b2d1"))
