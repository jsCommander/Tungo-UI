@tool
extends Theme

# --- Constants ---

const METAL: Script = preload("res://resources/themes/industrial_stylebox.gd")
const MONO: Font = preload("res://resources/fonts/roboto_mono_regular.tres")
const BOLD: Font = preload("res://resources/fonts/roboto_mono_bold.tres")

# --- Exports ---

@export var light: bool = false:
	set(value):
		light = value
		_configure()

# --- Lifecycle ---

func _init() -> void:
	_configure()

# --- Private ---

func _configure() -> void:
	var text: Color = Color("202932") if light else Color("edf0f3")
	var muted: Color = Color("46525b") if light else Color("a3adb7")
	var steel: Color = Color("6f7e89") if light else Color("73808b")
	var face: Color = Color("c4ccd2") if light else Color("242b31")
	var high: Color = Color("e9edf0") if light else Color("4b555f")
	var shadow: Color = Color("697680") if light else Color("070a0c")
	var background: Color = Color("d8dfe4") if light else Color("20262c")
	default_font = MONO
	default_font_size = 14
	set_color("background", "App", background)
	set_color("text", "App", text)
	set_color("muted", "App", muted)
	set_color("log_ui", "App", Color("225ba5") if light else Color("84b9ff"))
	set_color("log_core", "App", Color("216b4b") if light else Color("83d6ae"))
	set_color("log_service", "App", Color("6d3e99") if light else Color("c9abef"))
	set_color("log_ipc", "App", Color("805016") if light else Color("e7b77f"))
	set_color("log_warn", "App", Color("895600") if light else Color("ffd277"))
	set_color("log_error", "App", Color("a52832") if light else Color("ff8585"))
	set_color("steel", "Industrial", steel)
	set_color("slot", "Industrial", Color("64717b") if light else Color("0d1318"))
	set_color("selection", "Industrial", Color("725514") if light else Color("f1cb50"))
	set_color("font_color", "Label", text)
	set_type_variation("Muted", "Label")
	set_color("font_color", "Muted", muted)
	for heading: String in ["Heading", "SectionHeading", "BrandTitle"]:
		set_type_variation(heading, "Label")
		set_font("font", heading, BOLD)
		set_font_size("font_size", heading, 18 if heading != "BrandTitle" else 26)
	set_color("font_color", "BrandTitle", text)
	var app: StyleBoxFlat = _flat(background, 20, 96, 20, 20)
	set_type_variation("AppPanel", "PanelContainer")
	set_stylebox("panel", "AppPanel", app)
	set_stylebox("panel", "TabContainer", _flat(Color.TRANSPARENT, 0, 0, 0, 0))
	var surface: StyleBox = _metal(face, high if light else high.darkened(0.2), steel, shadow, 12, 0, Vector4(16, 16, 16, 16))
	surface.set("borderless", true)
	set_stylebox("surface", "Industrial", surface)
	set_stylebox("panel", "PanelContainer", surface)
	for index: int in 4:
		var variation: String = ["AlertInfo", "AlertSuccess", "AlertWarning", "AlertError"][index]
		var accent: Color = [Color("225ba5"), Color("216b4b"), Color("895600"), Color("a52832")][index] if light else [Color("84b9ff"), Color("83d6ae"), Color("ffd277"), Color("ff8585")][index]
		var alert: StyleBoxFlat = _flat(background.lerp(accent, 0.12), 12, 8, 8, 8)
		alert.border_width_left = 4
		alert.border_color = accent
		alert.set_corner_radius_all(7)
		set_type_variation(variation, "PanelContainer")
		set_stylebox("panel", variation, alert)
	set_stylebox("header", "Industrial", _metal(face.darkened(0.2), high, steel.darkened(0.2), shadow, 10, 0, Vector4.ZERO))
	var normal: StyleBox = _metal(face, high, steel, shadow, 9, 3, Vector4(16, 12, 16, 12))
	var hover: StyleBox = _metal(face.lightened(0.1), high.lightened(0.15), steel.lightened(0.2), shadow, 9, 3, Vector4(16, 12, 16, 12))
	var pressed: StyleBox = _metal(face.darkened(0.22), face, steel, shadow, 9, 0, Vector4(16, 14, 16, 10))
	var disabled: StyleBox = _metal(face, face, steel.darkened(0.35), shadow, 9, 1, Vector4(16, 12, 16, 12))
	var focus: StyleBoxFlat = _flat(Color.TRANSPARENT, 0, 0, 0, 0)
	focus.set_border_width_all(2)
	focus.border_color = Color("ebcf76") if not light else Color("725514")
	focus.set_corner_radius_all(8)
	focus.corner_detail = 1
	for control: String in ["Button", "OptionButton", "MenuButton", "CheckButton", "CheckBox"]:
		set_stylebox("normal", control, normal)
		set_stylebox("hover", control, hover)
		set_stylebox("pressed", control, pressed)
		set_stylebox("hover_pressed", control, pressed)
		set_stylebox("disabled", control, disabled)
		set_stylebox("focus", control, focus)
		set_color("font_color", control, text)
		set_color("font_hover_color", control, text)
		set_color("font_pressed_color", control, text)
		set_color("font_hover_pressed_color", control, text)
		set_color("font_disabled_color", control, muted)
	set_type_variation("IconButton", "Button")
	for state: String in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		var icon_button: StyleBox = get_stylebox(state, "Button").duplicate() as StyleBox
		_margins(icon_button, Vector4(8, 8, 8, 8))
		set_stylebox(state, "IconButton", icon_button)
	set_type_variation("CompactMenuButton", "MenuButton")
	for state: String in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		var compact: StyleBox = get_stylebox(state, "MenuButton").duplicate() as StyleBox
		_margins(compact, Vector4(6, 8, 6, 8))
		set_stylebox(state, "CompactMenuButton", compact)
	set_constant("arrow_margin", "OptionButton", 12)
	set_stylebox("separator", "HSeparator", _flat(steel.darkened(0.4), 0, 1, 0, 1))
	set_type_variation("NavButton", "Button")
	var nav: StyleBox = _metal(face, face.lightened(0.06), steel.darkened(0.25), shadow, 7, 2, Vector4(30, 10, 12, 10))
	nav.set("ribs", true)
	var nav_hover: StyleBox = _metal(face.lightened(0.1), high, steel.lightened(0.2), shadow, 7, 2, Vector4(30, 10, 12, 10))
	nav_hover.set("ribs", true)
	var selected: StyleBox = _metal(Color("22251d") if not light else Color("e5dbaf"), face, Color("c9b15c"), shadow, 7, 0, Vector4(30, 10, 12, 10))
	selected.set("ribs", true)
	selected.set("indicator", Color("f1cb50"))
	set_stylebox("normal", "NavButton", nav)
	set_stylebox("hover", "NavButton", nav_hover)
	set_stylebox("pressed", "NavButton", selected)
	set_stylebox("hover_pressed", "NavButton", selected)
	set_color("font_pressed_color", "NavButton", Color("ffe390") if not light else Color("4d3c0a"))
	set_color("font_hover_pressed_color", "NavButton", Color("ffe390") if not light else Color("4d3c0a"))
	set_type_variation("BottomNavButton", "Button")
	var bottom_idle: StyleBoxEmpty = StyleBoxEmpty.new()
	_margins(bottom_idle, Vector4(8, 4, 8, 4))
	var bottom_selected: StyleBox = selected.duplicate() as StyleBox
	bottom_selected.set("ribs", false)
	bottom_selected.set("indicator", Color.TRANSPARENT)
	_margins(bottom_selected, Vector4(8, 4, 8, 4))
	set_stylebox("normal", "BottomNavButton", bottom_idle)
	set_stylebox("hover", "BottomNavButton", bottom_selected)
	set_stylebox("pressed", "BottomNavButton", bottom_selected)
	set_stylebox("hover_pressed", "BottomNavButton", bottom_selected)
	set_type_variation("PowerButton", "Button")
	set_font("font", "PowerButton", BOLD)
	set_font_size("font_size", "PowerButton", 20)
	set_stylebox("focus", "PowerButton", StyleBoxEmpty.new())
	var red: StyleBox = _metal(Color("ed293a"), Color("ff5367"), Color("ff8290"), Color("53141c"), 18, 7, Vector4(22, 20, 22, 20))
	var red_hover: StyleBox = _metal(Color("f33c49"), Color("ff6978"), Color("ffacb4"), Color("53141c"), 18, 7, Vector4(22, 20, 22, 20))
	var red_pressed: StyleBox = _metal(Color("cf2031"), Color("ed293a"), Color("ff8290"), Color("53141c"), 18, 2, Vector4(22, 22, 22, 18))
	var green: StyleBox = _metal(Color("28755b"), Color("49a583"), Color("83c6a7"), Color("132e23"), 18, 7, Vector4(22, 20, 22, 20))
	var green_hover: StyleBox = _metal(Color("2f8666"), Color("55b591"), Color("96d9b8"), Color("132e23"), 18, 7, Vector4(22, 20, 22, 20))
	var green_pressed: StyleBox = _metal(Color("215f49"), Color("28755b"), Color("83c6a7"), Color("132e23"), 18, 2, Vector4(22, 22, 22, 18))
	set_stylebox("normal", "PowerButton", green)
	set_stylebox("hover", "PowerButton", green_hover)
	set_stylebox("disabled", "PowerButton", green_pressed)
	set_stylebox("pressed", "PowerButton", green_pressed)
	set_stylebox("hover_pressed", "PowerButton", green_pressed)
	for state: String in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_disabled_color"]:
		set_color(state, "PowerButton", Color.WHITE)
	set_type_variation("DisconnectButton", "PowerButton")
	set_stylebox("normal", "DisconnectButton", red)
	set_stylebox("hover", "DisconnectButton", red_hover)
	set_stylebox("disabled", "DisconnectButton", red_pressed)
	set_stylebox("pressed", "DisconnectButton", red_pressed)
	set_stylebox("hover_pressed", "DisconnectButton", red_pressed)
	var well: StyleBox = _metal(face.darkened(0.32), face, steel.darkened(0.2), shadow, 7, 0, Vector4(12, 12, 12, 12))
	well.set("recessed", true)
	for control: String in ["LineEdit", "TextEdit", "PopupMenu"]:
		set_stylebox("normal" if control != "PopupMenu" else "panel", control, well)
		set_stylebox("focus", control, focus)
		set_color("font_color", control, text)
		set_color("font_placeholder_color", control, muted)
	set_color("background_color", "TextEdit", Color.TRANSPARENT)
	set_stylebox("read_only", "TextEdit", well)
	set_color("font_readonly_color", "TextEdit", text)
	var log_well: StyleBox = _metal(Color("edf2f5"), Color("e2e8ec"), steel, shadow, 7, 0, Vector4(12, 12, 12, 12)) if light else well
	log_well.set("recessed", not light)
	set_stylebox("normal", "RichTextLabel", log_well)
	set_color("default_color", "RichTextLabel", text)
	set_color("font_color", "LinkButton", text)
	set_color("font_hover_color", "LinkButton", Color("bda357") if light else Color("f1cb50"))
	set_stylebox("hover", "PopupMenu", selected)
	var toggle_space: ImageTexture = ImageTexture.create_from_image(Image.create(64, 30, false, Image.FORMAT_RGBA8))
	for icon: String in ["checked", "unchecked", "checked_disabled", "unchecked_disabled", "checked_mirrored", "unchecked_mirrored"]:
		set_icon(icon, "CheckButton", toggle_space)
	var toggle_empty: StyleBoxEmpty = StyleBoxEmpty.new()
	_margins(toggle_empty, Vector4(0, 4, 0, 4))
	for state: String in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		set_stylebox(state, "CheckButton", toggle_empty)
	var checkbox_space: ImageTexture = ImageTexture.create_from_image(Image.create(30, 30, false, Image.FORMAT_RGBA8))
	for icon: String in ["checked", "unchecked", "checked_disabled", "unchecked_disabled"]:
		set_icon(icon, "CheckBox", checkbox_space)
	for state: String in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		set_stylebox(state, "CheckBox", toggle_empty)
	set_stylebox("switch_track", "Industrial", _metal(face.darkened(0.5), face.darkened(0.5), steel.darkened(0.3), shadow, 8, 0, Vector4.ZERO))
	set_stylebox("switch_off", "Industrial", _metal(face, high, steel, shadow, 5, 1, Vector4.ZERO))
	set_stylebox("switch_on", "Industrial", _metal(Color("958043"), Color("d1b65b"), Color("e3cd80"), shadow, 5, 1, Vector4.ZERO))
	var rail: StyleBoxLine = StyleBoxLine.new()
	rail.vertical = true
	rail.thickness = 2
	rail.color = steel.darkened(0.35) if light else face.lightened(0.18)
	_margins(rail, Vector4(7, 0, 7, 0))
	set_stylebox("scroll", "VScrollBar", rail)
	set_stylebox("scroll_focus", "VScrollBar", rail)
	for state: String in ["grabber", "grabber_highlight", "grabber_pressed"]:
		var thumb: StyleBox = _metal(face.lightened(0.08) if state == "grabber" else face.lightened(0.22), high, steel, shadow, 3, 0, Vector4(7, 22, 7, 22))
		thumb.set("grip", true)
		set_stylebox(state, "VScrollBar", thumb)
	var no_arrow: ImageTexture = ImageTexture.create_from_image(Image.create(1, 1, false, Image.FORMAT_RGBA8))
	for icon: String in ["increment", "increment_highlight", "increment_pressed", "decrement", "decrement_highlight", "decrement_pressed"]:
		set_icon(icon, "VScrollBar", no_arrow)


func _flat(color: Color, left: float, top: float, right: float, bottom: float) -> StyleBoxFlat:
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = color
	_margins(style, Vector4(left, top, right, bottom))
	return style


func _metal(face: Color, high: Color, rim: Color, shadow: Color, cut: float, depth: float, margins: Vector4) -> StyleBox:
	var style: StyleBox = METAL.new() as StyleBox
	style.set("face", face)
	style.set("highlight", high)
	style.set("rim", rim)
	style.set("shadow", shadow)
	style.set("cut", cut)
	style.set("depth", depth)
	_margins(style, margins)
	return style


func _margins(style: StyleBox, margins: Vector4) -> void:
	style.content_margin_left = margins.x
	style.content_margin_top = margins.y
	style.content_margin_right = margins.z
	style.content_margin_bottom = margins.w
