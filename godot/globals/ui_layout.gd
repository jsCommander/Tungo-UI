class_name UiLayout extends RefCounted

# --- Public ---

static func for_width(width: float) -> Constants.Layout:
	if width < Constants.PHONE_WIDTH:
		return Constants.Layout.PHONE
	return Constants.Layout.TABLET if width < Constants.DESKTOP_WIDTH else Constants.Layout.DESKTOP


static func content_margin(layout: Constants.Layout) -> int:
	return 8 if layout == Constants.Layout.PHONE else 12


static func sidebar_width(layout: Constants.Layout) -> float:
	match layout:
		Constants.Layout.PHONE:
			return 236.0
		Constants.Layout.TABLET:
			return 194.0
		_:
			return 224.0


static func vertical_session(available_width: float) -> bool:
	return available_width < Constants.SESSION_ROW_WIDTH


static func metrics_columns(available_width: float, layout: Constants.Layout) -> int:
	return 1 if layout == Constants.Layout.PHONE or available_width < Constants.METRICS_ROW_WIDTH else 3


static func appearance_columns(available_width: float) -> int:
	return 2 if available_width >= Constants.APPEARANCE_ROW_WIDTH else 1


static func power_size(available_width: float) -> Vector2:
	return Vector2(clampf(available_width * 0.32, 180.0, 300.0), lerpf(64.0, 88.0, _room(available_width)))


static func power_font_size(available_width: float) -> int:
	return roundi(lerpf(16.0, 22.0, _room(available_width)))


static func actuator_gap(available_width: float) -> int:
	return roundi(lerpf(12.0, 24.0, _room(available_width)))

# --- Private ---

static func _room(available_width: float) -> float:
	return clampf((available_width - 320.0) / 700.0, 0.0, 1.0)
