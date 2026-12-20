extends RefCounted

# --- Public ---

static func rows_that_fit(height: float, row_height: float, insets: float) -> int:
	return maxi(0, floori((height - insets) / row_height))


static func visible_area(viewport_rect: Rect2, to_screen: Transform2D, screen_rect: Rect2) -> Rect2:
	var area: Rect2 = to_screen * viewport_rect
	return area.intersection(screen_rect) if screen_rect.has_area() else area
