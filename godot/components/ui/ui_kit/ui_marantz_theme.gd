@tool
extends Theme

# --- Constants ---

const INK: Color = Color("22272a")
const MUTED: Color = Color("495257")
const BLUE: Color = Color("77d4ff")
const LIGHT_BLUE: Color = Color("bcecff")
const GLASS: Color = Color("0d283d")

# --- Lifecycle ---

func _init() -> void:
	default_font_size = 15
	set_color("font_color", "Label", INK)
	set_type_variation(&"KitHeading", &"Label")
	set_font_size("font_size", "KitHeading", 22)
	set_type_variation(&"KitMuted", &"Label")
	set_font_size("font_size", "KitMuted", 13)
	set_color("font_color", "KitMuted", MUTED)
	set_type_variation(&"KitReadout", &"Label")
	set_color("font_color", "KitReadout", LIGHT_BLUE)
	set_type_variation(&"KitStripValue", &"KitReadout")
	set_font_size("font_size", "KitStripValue", 12)
	set_type_variation(&"KitSurface", &"Panel")
	set_stylebox("panel", "KitSurface", _surface())
	_configure_buttons()
	_configure_glass()
	_configure_slider()
	_configure_application()


# --- Private ---

func _configure_application() -> void:
	set_stylebox("panel", "PanelContainer", StyleBoxEmpty.new())
	set_type_variation(&"KitDialog", &"PanelContainer")
	set_stylebox("panel", "TabContainer", StyleBoxEmpty.new())
	set_stylebox("panel", "ScrollContainer", StyleBoxEmpty.new())
	var page_insets: StyleBoxEmpty = StyleBoxEmpty.new()
	page_insets.content_margin_left = 8.0
	page_insets.content_margin_right = 8.0
	set_type_variation(&"KitDesktopPage", &"ScrollContainer")
	set_stylebox("panel", "KitDesktopPage", page_insets)
	var dialog: StyleBoxFlat = _flat(Color("dfe6e9"), INK, Vector4(12, 12, 12, 12))
	dialog.set_border_width_all(2)
	set_stylebox("panel", "KitDialog", dialog)
	set_color("log_ui", "App", Color("9bcdff"))
	set_color("log_core", "App", LIGHT_BLUE)
	set_color("log_service", "App", Color("d2bff8"))
	set_color("log_ipc", "App", Color("e6c19a"))
	set_color("log_warn", "App", Color("ffd277"))
	set_color("log_error", "App", Color("ff9c99"))
	var variations: Array[StringName] = [&"AlertInfo", &"AlertSuccess", &"AlertWarning", &"AlertError"]
	var accents: Array[Color] = [Color("347699"), Color("43765f"), Color("9a691d"), Color("a52832")]
	for index: int in variations.size():
		var variation: StringName = variations[index]
		var accent: Color = accents[index]
		set_type_variation(variation, &"PanelContainer")
		var surface: StyleBoxFlat = _flat(Color("ecf0f2").lerp(accent, 0.12), accent, Vector4(9, 6, 9, 6))
		surface.border_width_left = 3
		surface.shadow_color = Color(0, 0, 0, 0.24)
		surface.shadow_size = 6
		surface.shadow_offset = Vector2(0, 2)
		set_stylebox("panel", variation, surface)


func _configure_buttons() -> void:
	var raised: StyleBoxTexture = _metal(Color("f5f7f8"), Color("d4dcdf"), Color("b5c0c6"), Color("768188"), false)
	var hover: StyleBoxTexture = _metal(Color.WHITE, Color("e0e6e9"), Color("bcc7cd"), Color("768188"), false)
	var pressed: StyleBoxTexture = _metal(Color("abb8bf"), Color("cbd4d8"), Color("e7edee"), Color("849196"), true)
	var disabled: StyleBoxFlat = _flat(Color("c8d0d2"), Color("a1aaad"), Vector4(10, 7, 10, 7))
	set_stylebox("normal", "Button", raised)
	set_stylebox("hover", "Button", hover)
	set_stylebox("pressed", "Button", pressed)
	set_stylebox("hover_pressed", "Button", pressed)
	set_stylebox("disabled", "Button", disabled)
	set_stylebox("focus", "Button", _focus())
	for state: String in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		set_color(state, "Button", INK)
	set_color("font_disabled_color", "Button", Color("56636b"))
	set_constant("h_separation", "Button", 7)
	set_type_variation(&"KitNav", &"Button")
	set_icon("lamp_on", "KitNav", _lamp(BLUE, Color("2f7da4")))
	set_icon("lamp_off", "KitNav", _lamp(Color("535e65"), Color("29343b")))
	set_type_variation(&"KitPower", &"Button")
	set_font_size("font_size", "KitPower", 17)
	set_type_variation(&"KitConnect", &"KitPower")
	set_stylebox("normal", "KitConnect", _metal(Color("34875e"), Color("226e4b"), Color("145238"), Color("104b31"), false))
	set_stylebox("hover", "KitConnect", _metal(Color("3a9468"), Color("287952"), Color("185c3d"), Color("104b31"), false))
	var green_pressed: StyleBoxTexture = _metal(Color("174e37"), Color("22684a"), Color("2c7a55"), Color("103c29"), true)
	set_stylebox("pressed", "KitConnect", green_pressed)
	set_stylebox("hover_pressed", "KitConnect", green_pressed)
	set_stylebox("disabled", "KitConnect", _flat(Color("466459"), Color("314b41"), Vector4(10, 7, 10, 7)))
	for state: String in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color", "font_disabled_color"]:
		set_color(state, "KitConnect", Color("f5fbff"))
	set_type_variation(&"KitDisconnect", &"KitPower")
	var red: StyleBoxTexture = _metal(Color("782c32"), Color("97373e"), Color("a5444b"), Color("531e23"), true)
	var red_hover: StyleBoxTexture = _metal(Color("943239"), Color("ac4047"), Color("b74750"), Color("631f26"), true)
	set_stylebox("normal", "KitDisconnect", red)
	set_stylebox("pressed", "KitDisconnect", red)
	set_stylebox("hover", "KitDisconnect", red_hover)
	set_stylebox("hover_pressed", "KitDisconnect", red_hover)
	set_stylebox("disabled", "KitDisconnect", _flat(Color("76494d"), Color("5b363a"), Vector4(10, 7, 10, 7)))
	for state: String in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color", "font_disabled_color"]:
		set_color(state, "KitDisconnect", Color("fff5f4"))
	set_type_variation(&"KitSwitch", &"Button")
	var invisible: StyleBoxEmpty = StyleBoxEmpty.new()
	invisible.content_margin_right = 62
	for state: String in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		set_stylebox(state, "KitSwitch", invisible)
	set_stylebox("focus", "KitSwitch", _focus())
	var switch_colors: Dictionary[String, Color] = {
		"track_off": Color("252e34"),
		"track_on": Color("665022"),
		"thumb_off": Color("a3adb7"),
		"thumb_on": Color("f1cb50"),
	}
	for state: String in switch_colors:
		var fill: Color = switch_colors[state]
		var part: StyleBoxFlat = _flat(fill, fill.lightened(0.25), Vector4.ZERO)
		part.set_corner_radius_all(6)
		set_stylebox(state, "KitSwitch", part)


func _configure_glass() -> void:
	var glass: StyleBoxFlat = _flat(GLASS, Color("344955"), Vector4(9, 7, 9, 7))
	var focus_glass: StyleBoxFlat = _flat(GLASS, BLUE, Vector4(9, 7, 9, 7))
	var selection: StyleBoxFlat = _flat(Color("205477"), Color("205477"), Vector4(8, 4, 8, 4))
	set_type_variation(&"KitGlass", &"PanelContainer")
	set_stylebox("panel", "KitGlass", glass)
	set_type_variation(&"KitJournal", &"RichTextLabel")
	set_stylebox("normal", "KitJournal", glass)
	set_color("default_color", "KitJournal", LIGHT_BLUE)
	set_font_size("normal_font_size", "KitJournal", 13)
	for control: String in ["LineEdit", "TextEdit", "OptionButton"]:
		set_stylebox("normal", control, glass)
		set_stylebox("focus", control, focus_glass if control != "OptionButton" else _focus())
		for state: String in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
			set_color(state, control, LIGHT_BLUE)
		set_color("font_placeholder_color", control, Color("98c3d9"))
		set_color("caret_color", control, BLUE)
		set_color("selection_color", control, Color("265e84"))
	for state: String in ["hover", "pressed", "hover_pressed", "disabled"]:
		set_stylebox(state, "OptionButton", glass)
	set_color("font_disabled_color", "OptionButton", Color("8baab9"))
	set_icon("arrow", "OptionButton", _chevron())
	set_constant("arrow_margin", "OptionButton", 9)
	set_type_variation(&"KitSelect", &"Button")
	var select_glass: StyleBox = glass.duplicate() as StyleBox
	select_glass.content_margin_right = 30
	for state: String in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		set_stylebox(state, "KitSelect", select_glass)
	for state: String in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		set_color(state, "KitSelect", LIGHT_BLUE)
	set_color("font_disabled_color", "KitSelect", Color("8baab9"))
	set_stylebox("focus", "KitSelect", _focus())
	set_type_variation(&"KitSelectPopup", &"PopupPanel")
	set_stylebox("panel", "KitSelectPopup", StyleBoxEmpty.new())
	set_type_variation(&"KitSelectOptions", &"ItemList")
	set_stylebox("panel", "KitSelectOptions", glass)
	var plain_option: StyleBoxEmpty = StyleBoxEmpty.new()
	for state: String in ["hovered", "hovered_selected", "hovered_selected_focus", "selected", "selected_focus", "focus"]:
		set_stylebox(state, "KitSelectOptions", plain_option)
	set_stylebox("cursor", "KitSelectOptions", _focus())
	set_color("font_color", "KitSelectOptions", LIGHT_BLUE)
	set_color("font_hovered_color", "KitSelectOptions", LIGHT_BLUE)
	set_color("font_selected_color", "KitSelectOptions", LIGHT_BLUE)
	set_color("font_hovered_selected_color", "KitSelectOptions", LIGHT_BLUE)
	set_color("choice_color", "KitSelectOptions", Color("f1cb50"))
	set_constant("h_separation", "KitSelectOptions", 8)
	set_constant("v_separation", "KitSelectOptions", 14)
	set_stylebox("panel", "PopupMenu", glass)
	set_stylebox("hover", "PopupMenu", selection)
	set_color("font_color", "PopupMenu", LIGHT_BLUE)
	set_color("font_hover_color", "PopupMenu", Color.WHITE)
	set_constant("v_separation", "PopupMenu", 9)
	var empty: Image = Image.create_empty(11, 10, false, Image.FORMAT_RGBA8)
	set_icon("radio_unchecked", "PopupMenu", ImageTexture.create_from_image(empty))
	for pixel: Vector2i in [Vector2i(1, 4), Vector2i(2, 5), Vector2i(3, 6), Vector2i(4, 7), Vector2i(5, 6), Vector2i(6, 5), Vector2i(7, 4), Vector2i(8, 3), Vector2i(9, 2)]:
		empty.set_pixelv(pixel, BLUE)
	set_icon("radio_checked", "PopupMenu", ImageTexture.create_from_image(empty))
	var checkbox: Image = Image.create_empty(20, 20, false, Image.FORMAT_RGBA8)
	checkbox.fill(Color("617384"))
	checkbox.fill_rect(Rect2i(1, 1, 18, 18), GLASS)
	set_icon("unchecked", "CheckBox", ImageTexture.create_from_image(checkbox))
	checkbox.blend_rect(empty, Rect2i(0, 0, 11, 10), Vector2i(4, 5))
	set_icon("checked", "CheckBox", ImageTexture.create_from_image(checkbox))
	set_color("background_color", "TextEdit", Color.TRANSPARENT)
	set_stylebox("read_only", "TextEdit", glass)
	set_color("font_readonly_color", "TextEdit", LIGHT_BLUE)


func _configure_slider() -> void:
	set_stylebox("slider", "HSlider", _flat(Color("315365"), Color("315365"), Vector4(0, 3, 0, 3)))
	set_stylebox("grabber_area", "HSlider", _flat(BLUE, BLUE, Vector4(0, 3, 0, 3)))
	set_stylebox("grabber_area_highlight", "HSlider", get_stylebox("grabber_area", "HSlider"))
	var texture: ImageTexture = _slider_thumb(Color("f5f8fa"), Color("acbcc7"), Color("7f8e98"))
	set_icon("grabber", "HSlider", texture)
	set_icon("grabber_highlight", "HSlider", texture)
	set_icon("grabber_disabled", "HSlider", texture)
	set_type_variation(&"KitScale", &"HSlider")
	set_type_variation(&"KitVerticalScale", &"VSlider")
	set_type_variation(&"KitTouchVerticalScale", &"KitVerticalScale")
	var vertical_track: Vector4 = Vector4(3, 0, 3, 0)
	var slot: StyleBoxFlat = _flat(Color("07151f"), Color("355063"), vertical_track)
	set_stylebox("slider", "KitVerticalScale", slot)
	var touch_slot: StyleBoxFlat = slot.duplicate() as StyleBoxFlat
	# Align the painted slot with the thumb, toward the edge of the wider touch lane.
	touch_slot.set_expand_margin(SIDE_LEFT, -10.0)
	touch_slot.set_expand_margin(SIDE_RIGHT, 10.0)
	set_stylebox("slider", "KitTouchVerticalScale", touch_slot)
	var no_fill: StyleBoxEmpty = StyleBoxEmpty.new()
	set_stylebox("grabber_area", "KitVerticalScale", no_fill)
	set_stylebox("grabber_area_highlight", "KitVerticalScale", no_fill)
	_set_scroll_thumb("grabber", "normal")
	_set_scroll_thumb("grabber_highlight", "hover")


func _set_scroll_thumb(icon_name: String, button_state: String) -> void:
	var button_face: StyleBoxTexture = get_stylebox(button_state, "Button") as StyleBoxTexture
	var thumb: Image = button_face.texture.get_image()
	thumb.resize(20, 48, Image.INTERPOLATE_BILINEAR)
	for y: int in [21, 25]:
		thumb.fill_rect(Rect2i(5, y, 10, 1), Color("95a2a9"))
		thumb.fill_rect(Rect2i(5, y + 1, 10, 1), Color("e7eef0"))
	set_icon(icon_name, "KitVerticalScale", ImageTexture.create_from_image(thumb))
	var touch_thumb: Image = Image.create_empty(48, 48, false, Image.FORMAT_RGBA8)
	touch_thumb.blit_rect(thumb, Rect2i(0, 0, 20, 48), Vector2i(24, 0))
	set_icon(icon_name, "KitTouchVerticalScale", ImageTexture.create_from_image(touch_thumb))


func _slider_thumb(top: Color, bottom: Color, rim: Color) -> ImageTexture:
	var thumb: Image = Image.create_empty(13, 18, false, Image.FORMAT_RGBA8)
	thumb.fill(rim)
	for y: int in range(1, 17):
		var color: Color = top.lerp(bottom, float(y - 1) / 15.0)
		thumb.fill_rect(Rect2i(1, y, 11, 1), color)
	return ImageTexture.create_from_image(thumb)


func _metal(top: Color, middle: Color, bottom: Color, rim: Color, pressed: bool) -> StyleBoxTexture:
	const WIDTH: int = 20
	const HEIGHT: int = 40
	var image: Image = Image.create_empty(WIDTH, HEIGHT, false, Image.FORMAT_RGBA8)
	for y: int in HEIGHT:
		var position: float = float(y) / float(HEIGHT - 1)
		var fill: Color = top.lerp(middle, position / 0.67) if position < 0.67 else middle.lerp(bottom, (position - 0.67) / 0.33)
		image.fill_rect(Rect2i(0, y, WIDTH, 1), fill)
	for x: int in WIDTH:
		image.set_pixel(x, 0, rim if pressed else Color.WHITE)
		image.set_pixel(x, HEIGHT - 1, Color("e7eef0") if pressed else rim)
	for y: int in range(1, HEIGHT - 1):
		image.set_pixel(0, y, rim)
		image.set_pixel(WIDTH - 1, y, rim)
	for point: Vector2i in [Vector2i.ZERO, Vector2i(WIDTH - 1, 0), Vector2i(0, HEIGHT - 1), Vector2i(WIDTH - 1, HEIGHT - 1)]:
		image.set_pixelv(point, Color.TRANSPARENT)
	var style: StyleBoxTexture = StyleBoxTexture.new()
	style.texture = ImageTexture.create_from_image(image)
	for side: Side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		style.set_texture_margin(side, 3)
		style.set_content_margin(side, 10 if side in [SIDE_LEFT, SIDE_RIGHT] else 7)
	return style


func _surface() -> StyleBoxTexture:
	var gradient: Gradient = Gradient.new()
	gradient.colors = PackedColorArray([Color("eef1f1"), Color("cbd3d5")])
	var texture: GradientTexture2D = GradientTexture2D.new()
	texture.gradient = gradient
	texture.fill_to = Vector2(0, 1)
	var style: StyleBoxTexture = StyleBoxTexture.new()
	style.texture = texture
	return style


func _flat(background: Color, border: Color, margins: Vector4) -> StyleBoxFlat:
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = background
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(3)
	style.content_margin_left = margins.x
	style.content_margin_top = margins.y
	style.content_margin_right = margins.z
	style.content_margin_bottom = margins.w
	return style


func _focus() -> StyleBoxFlat:
	var style: StyleBoxFlat = _flat(Color.TRANSPARENT, Color("1977a8"), Vector4.ZERO)
	style.set_border_width_all(2)
	style.set_expand_margin_all(2)
	return style


func _lamp(center: Color, edge: Color) -> ImageTexture:
	var image: Image = Image.create_empty(12, 12, false, Image.FORMAT_RGBA8)
	for y: int in 12:
		for x: int in 12:
			var distance: float = Vector2(x, y).distance_to(Vector2(5.5, 5.5))
			if distance < 5.5:
				var color: Color = center.lerp(edge, clampf(distance / 5.5, 0.0, 1.0))
				color.a = clampf(5.5 - distance, 0.0, 1.0)
				image.set_pixel(x, y, color)
	return ImageTexture.create_from_image(image)


func _chevron() -> ImageTexture:
	var image: Image = Image.create_empty(11, 8, false, Image.FORMAT_RGBA8)
	for x: int in range(1, 10):
		var y: int = 5 - absi(5 - x)
		image.set_pixel(x, y, BLUE)
		image.set_pixel(x, y + 1, BLUE)
	return ImageTexture.create_from_image(image)
