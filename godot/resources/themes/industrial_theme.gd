@tool
extends Theme

# --- Constants ---

const METAL: Script = preload("res://resources/themes/industrial_stylebox.gd")
const MONO: Font = preload("res://resources/fonts/roboto_mono_regular.tres")
const BOLD: Font = preload("res://resources/fonts/roboto_mono_bold.tres")
const CHECKED_ICON: String = "res://assets/ui/icons/lucide/square-check.svg"
const UNCHECKED_ICON: String = "res://assets/ui/icons/lucide/square.svg"
const BUTTON_STATES: Array[String] = ["normal", "hover", "pressed", "hover_pressed", "disabled"]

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
	var text: Color = Color("22292f") if light else Color("edf0f3")
	var muted: Color = Color("535d64") if light else Color("a3adb7")
	var steel: Color = Color("81898c") if light else Color("73808b")
	var face: Color = Color("edeeeb") if light else Color("242b31")
	var high: Color = Color.WHITE if light else Color("4b555f")
	var shadow: Color = Color("92999c") if light else Color("070a0c")
	var background: Color = Color("e5e6e3") if light else Color("20262c")
	var gold_icon: Color = Color("3b2709") if light else Color("ffdb68")
	default_font = MONO
	default_font_size = 14
	set_color("background", "App", background)
	set_color("text", "App", text)
	set_color("muted", "App", muted)
	var journal_colors: Array[String] = ["log_ui", "log_core", "log_service", "log_ipc", "log_warn", "log_error"]
	var dark_journal: Array[Color] = [Color("84b9ff"), Color("83d6ae"), Color("c9abef"), Color("e7b77f"), Color("ffd277"), Color("ff8585")]
	var light_journal: Array[Color] = [Color("225ba5"), Color("216b4b"), Color("6d3e99"), Color("805016"), Color("895600"), Color("a52832")]
	for index: int in journal_colors.size():
		set_color(journal_colors[index], "App", light_journal[index] if light else dark_journal[index])
		set_color(journal_colors[index], "AppDarkJournal", dark_journal[index])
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
	set_type_variation(&"KitCanvas", &"PanelContainer")
	set_stylebox("panel", "KitCanvas", _flat(background, 0, 0, 0, 0))
	var app: StyleBoxFlat = _flat(background, 20, 96, 20, 20)
	set_type_variation("AppPanel", "PanelContainer")
	set_stylebox("panel", "AppPanel", app)
	set_stylebox("panel", "TabContainer", _flat(Color.TRANSPARENT, 0, 0, 0, 0))
	var panel_highlight: Color = high if light else high.darkened(0.2)
	var panel_insets: Vector4 = Vector4(16, 16, 16, 16)
	var surface: StyleBox = _metal(face, panel_highlight, steel, shadow, 12, 0, panel_insets)
	surface.set("borderless", true)
	set_stylebox("surface", "Industrial", surface)
	set_stylebox("panel", "PanelContainer", surface)
	set_type_variation(&"KitDialog", &"PanelContainer")
	var dialog_outline: Color = Color("737b7f") if light else shadow
	set_stylebox("panel", "KitDialog", _metal(face, panel_highlight, steel.darkened(0.35), dialog_outline, 12, 0, panel_insets))
	for index: int in 4:
		var variation: String = ["AlertInfo", "AlertSuccess", "AlertWarning", "AlertError"][index]
		var accent: Color = [Color("225ba5"), Color("216b4b"), Color("895600"), Color("a52832")][index] if light else [Color("84b9ff"), Color("83d6ae"), Color("ffd277"), Color("ff8585")][index]
		var alert: StyleBoxFlat = _flat(background.lerp(accent, 0.12), 12, 8, 8, 8)
		alert.border_width_left = 4
		alert.border_color = accent
		alert.set_corner_radius_all(7)
		alert.shadow_color = Color(0, 0, 0, 0.24 if light else 0.5)
		alert.shadow_size = 6
		alert.shadow_offset = Vector2(0, 2)
		set_type_variation(variation, "PanelContainer")
		set_stylebox("panel", variation, alert)
	set_stylebox("header", "Industrial", _metal(face.darkened(0.2), high, steel.darkened(0.2), shadow, 10, 0, Vector4.ZERO))
	var button_face: Color = Color("f5f5f2") if light else face
	var button_rim: Color = Color("e4e6e4") if light else steel
	var hover_face: Color = Color.WHITE if light else face.lightened(0.1)
	var normal: StyleBox = _metal(button_face, high, button_rim, shadow, 9, 3, Vector4(16, 12, 16, 12))
	set_type_variation(&"KitRaisedCard", &"PanelContainer")
	var card_insets: Vector4 = Vector4(10, 10, 10, 10)
	var card: StyleBox = _metal(button_face, high, button_rim, shadow, 11, 3, card_insets) if light else _metal(face.lightened(0.06), high, steel.darkened(0.18), shadow, 11, 4, card_insets)
	set_stylebox("panel", "KitRaisedCard", card)
	set_type_variation(&"KitProfileRow", &"PanelContainer")
	var profile_row: StyleBoxFlat = _flat(button_face if light else face.lightened(0.06), 10, 10, 10, 10)
	profile_row.set_corner_radius_all(9)
	profile_row.corner_detail = 1
	set_stylebox("panel", "KitProfileRow", profile_row)
	var hover: StyleBox = _metal(hover_face, high.lightened(0.15), button_rim.lightened(0.2), shadow, 9, 3, Vector4(16, 12, 16, 12))
	var pressed: StyleBox = _metal(face.darkened(0.08 if light else 0.13), face, button_rim, shadow, 9, 0, Vector4(16, 12, 16, 12))
	pressed.set("recessed", true)
	var disabled: StyleBox = _metal(face, face, steel.darkened(0.35), shadow, 9, 1, Vector4(16, 12, 16, 12))
	var focus: StyleBoxFlat = _flat(Color.TRANSPARENT, 0, 0, 0, 0)
	focus.set_border_width_all(2)
	focus.border_color = Color("ebcf76") if not light else Color("725514")
	focus.set_corner_radius_all(8)
	focus.corner_detail = 1
	var button_focus: StyleBoxFlat = focus.duplicate() as StyleBoxFlat
	button_focus.border_color = Color("496579") if light else Color("96b2c5")
	var no_focus: StyleBoxEmpty = StyleBoxEmpty.new()
	set_stylebox("keyboard_focus", "Button", button_focus)
	for control: String in ["Button", "OptionButton", "MenuButton", "CheckButton", "CheckBox"]:
		set_stylebox("normal", control, normal)
		set_stylebox("hover", control, hover)
		set_stylebox("pressed", control, pressed)
		set_stylebox("hover_pressed", control, pressed)
		set_stylebox("disabled", control, disabled)
		set_stylebox("focus", control, no_focus)
		set_font("font", control, MONO)
		set_color("font_color", control, text)
		set_color("font_hover_color", control, text)
		set_color("font_pressed_color", control, text)
		set_color("font_hover_pressed_color", control, text)
		set_color("font_disabled_color", control, muted)
	_set_button_insets(&"KitButton", &"Button", Vector4(16, 6, 16, 6))
	_set_button_insets(&"KitSelect", &"Button", Vector4(12, 6, 32, 6))
	_set_button_insets(&"KitIconButton", &"Button", Vector4(8, 6, 8, 6))
	set_constant("icon_max_width", "KitIconButton", 24)
	set_constant("h_separation", "KitIconButton", 8)
	for state: String in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
		set_color("icon_%s_color" % state, "KitIconButton", text)
	set_color("icon_disabled_color", "KitIconButton", Color(muted, 0.65))
	set_type_variation("CompactMenuButton", "MenuButton")
	for state: String in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		var compact: StyleBox = get_stylebox(state, "MenuButton").duplicate() as StyleBox
		_margins(compact, Vector4(6, 8, 6, 8))
		set_stylebox(state, "CompactMenuButton", compact)
	set_constant("arrow_margin", "OptionButton", 12)
	set_stylebox("separator", "HSeparator", _flat(steel.darkened(0.4), 0, 1, 0, 1))
	set_type_variation("NavButton", "Button")
	var nav_insets: Vector4 = Vector4(14, 10, 12, 10)
	var nav: StyleBox = _metal(button_face, high if light else face.lightened(0.06), button_rim if light else steel.darkened(0.25), shadow, 7, 2, nav_insets)
	var nav_hover: StyleBox = _metal(hover_face, high, button_rim.lightened(0.2), shadow, 7, 2, nav_insets)
	var selected_face: Color = Color("f6e8c8") if light else Color("22251d")
	var selected_rim: Color = Color("b88932") if light else Color("c9b15c")
	var selected_text: Color = Color("271a05") if light else Color("ffe390")
	var selected_shadow: Color = Color("b88932") if light else shadow
	var selected: StyleBox = _metal(selected_face, face, selected_rim, selected_shadow, 7, 0, nav_insets)
	selected.set("recessed", true)
	var glow: GradientTexture2D = _navigation_glow()
	selected.set("icon_glow", glow)
	set_stylebox("normal", "NavButton", nav)
	set_stylebox("hover", "NavButton", nav_hover)
	set_stylebox("pressed", "NavButton", selected)
	set_stylebox("hover_pressed", "NavButton", selected)
	set_type_variation(&"KitToggleButton", &"KitButton")
	var active: StyleBox = _metal(selected_face, face, selected_rim, selected_shadow, 9, 0, Vector4(16, 6, 16, 6))
	active.set("recessed", true)
	for state: String in ["normal", "hover", "disabled"]:
		set_stylebox(state, "KitToggleButton", get_stylebox(state, "KitButton"))
	for state: String in ["pressed", "hover_pressed"]:
		set_stylebox(state, "KitToggleButton", active)
		set_color("font_%s_color" % state, "KitToggleButton", selected_text)
		set_color("font_%s_color" % state, "NavButton", selected_text)
	_set_button_insets(&"KitLabeledIconButton", &"KitButton", Vector4(12, 6, 12, 6))
	set_constant("h_separation", "KitLabeledIconButton", 8)
	set_constant("icon_max_width", "KitLabeledIconButton", 22)
	for state: String in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
		set_color("icon_%s_color" % state, "KitLabeledIconButton", text)
	set_color("icon_disabled_color", "KitLabeledIconButton", Color(muted, 0.65))
	_set_button_insets(&"KitLabeledToggleButton", &"KitToggleButton", Vector4(12, 6, 12, 6))
	for variant: String in ["NavButton", "KitLabeledToggleButton"]:
		set_constant("h_separation", variant, 8)
		set_constant("icon_max_width", variant, 22)
		set_color("icon_normal_color", variant, text if light else muted)
		set_color("icon_hover_color", variant, text)
		set_color("icon_focus_color", variant, text)
		for state: String in ["pressed", "hover_pressed"]:
			set_color("icon_%s_color" % state, variant, gold_icon)
	for state: String in ["pressed", "hover_pressed"]:
		get_stylebox(state, "KitLabeledToggleButton").set("icon_glow", glow)
	set_type_variation("PowerButton", "Button")
	set_font("font", "PowerButton", BOLD)
	set_font_size("font_size", "PowerButton", 20)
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
	var well: StyleBox = _metal(Color("fafbf8") if light else face.darkened(0.32), face, button_rim if light else steel.darkened(0.2), shadow, 7, 0, Vector4(12, 12, 12, 12))
	well.set("recessed", true)
	for control: String in ["LineEdit", "TextEdit", "PopupMenu"]:
		set_stylebox("normal" if control != "PopupMenu" else "panel", control, well)
		set_stylebox("focus", control, focus)
		set_color("font_color", control, text)
		set_color("font_placeholder_color", control, muted)
	set_color("background_color", "TextEdit", Color.TRANSPARENT)
	set_type_variation(&"KitField", &"LineEdit")
	var field: StyleBox = well.duplicate() as StyleBox
	_margins(field, Vector4(12, 6, 12, 6))
	set_stylebox("normal", "KitField", field)
	set_stylebox("read_only", "KitField", field)
	set_stylebox("read_only", "TextEdit", well)
	set_color("font_readonly_color", "TextEdit", text)
	var log_well: StyleBox = _metal(Color("f6f7f4"), face, button_rim, shadow, 7, 0, Vector4(12, 12, 12, 12)) if light else well
	log_well.set("recessed", not light)
	set_stylebox("normal", "RichTextLabel", log_well)
	set_color("default_color", "RichTextLabel", text)
	set_color("font_color", "LinkButton", text)
	set_color("font_hover_color", "LinkButton", Color("bda357") if light else Color("f1cb50"))
	set_stylebox("hover", "PopupMenu", selected)
	set_type_variation(&"KitSelectPopup", &"PopupPanel")
	set_stylebox("panel", "KitSelectPopup", StyleBoxEmpty.new())
	set_type_variation(&"KitSelectOptions", &"ItemList")
	set_stylebox("panel", "KitSelectOptions", well)
	var plain_option: StyleBoxEmpty = StyleBoxEmpty.new()
	set_type_variation(&"KitMultiSelectOptions", &"PopupMenu")
	set_stylebox("hover", "KitMultiSelectOptions", plain_option)
	set_color("font_hover_color", "KitMultiSelectOptions", text)
	for state: String in ["hovered", "hovered_selected", "hovered_selected_focus", "selected", "selected_focus", "focus"]:
		set_stylebox(state, "KitSelectOptions", plain_option)
	set_stylebox("cursor", "KitSelectOptions", focus)
	set_color("font_color", "KitSelectOptions", text)
	set_color("font_hovered_color", "KitSelectOptions", text)
	set_color("font_selected_color", "KitSelectOptions", text)
	set_color("font_hovered_selected_color", "KitSelectOptions", text)
	set_color("choice_color", "KitSelectOptions", get_color("selection", "Industrial"))
	set_constant("h_separation", "KitSelectOptions", 8)
	set_constant("v_separation", "KitSelectOptions", 14)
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
	set_type_variation(&"KitCheckbox", &"CheckBox")
	for state: String in BUTTON_STATES:
		set_stylebox(state, "KitCheckbox", get_stylebox(state, "KitLabeledIconButton"))
	set_constant("h_separation", "KitCheckbox", 8)
	set_constant("icon_max_width", "KitCheckbox", 22)
	# The editor may load the project theme before the first SVG import.
	if ResourceLoader.exists(CHECKED_ICON) and ResourceLoader.exists(UNCHECKED_ICON):
		var checked: Texture2D = load(CHECKED_ICON) as Texture2D
		var unchecked: Texture2D = load(UNCHECKED_ICON) as Texture2D
		set_icon("checked", "KitCheckbox", checked)
		set_icon("unchecked", "KitCheckbox", unchecked)
		set_icon("checked_disabled", "KitCheckbox", checked)
		set_icon("unchecked_disabled", "KitCheckbox", unchecked)
	set_color("checkbox_checked_color", "KitCheckbox", gold_icon)
	set_color("checkbox_unchecked_color", "KitCheckbox", muted)
	var track_off: StyleBox = _metal(face.darkened(0.32), high, steel.darkened(0.24), shadow, 9, 1, Vector4.ZERO)
	track_off.set("recessed", true)
	var track_on: StyleBox = _metal(Color("665022") if light else Color("483718"), high, Color("b58a3c"), shadow, 9, 1, Vector4.ZERO)
	track_on.set("recessed", true)
	set_stylebox("track_off", "KitSwitch", track_off)
	set_stylebox("track_on", "KitSwitch", track_on)
	set_stylebox("thumb_off", "KitSwitch", _metal(steel, high.lightened(0.2), steel.lightened(0.22), shadow, 6, 2, Vector4.ZERO))
	set_stylebox("thumb_on", "KitSwitch", _metal(Color("f1cb50"), Color("fff0a6"), Color("e7ab35"), shadow, 6, 2, Vector4.ZERO))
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
	_configure_panel_scrollbar(steel, shadow)
	_configure_components(log_well, toggle_empty, text)


func _configure_panel_scrollbar(steel: Color, shadow: Color) -> void:
	set_type_variation(&"KitPanelScrollbar", &"VScrollBar")
	var rail: StyleBoxFlat = _flat(Color("d5dce1") if light else Color("0d1115"), 7, 0, 7, 0)
	rail.border_color = Color("a6b0b8") if light else Color("323b44")
	rail.set_border_width_all(1)
	rail.set_corner_radius_all(3)
	set_stylebox("scroll", "KitPanelScrollbar", rail)
	set_stylebox("scroll_focus", "KitPanelScrollbar", rail)
	for state: String in ["grabber", "grabber_highlight", "grabber_pressed"]:
		var color: Color = steel.lightened(0.18) if state == "grabber_highlight" else steel
		var thumb: StyleBox = _metal(color.darkened(0.25), color, color, shadow, 4, 0, Vector4(6, 12, 6, 12))
		thumb.set("recessed", state == "grabber_pressed")
		set_stylebox(state, "KitPanelScrollbar", thumb)


func _set_button_insets(variation: StringName, base: StringName, insets: Vector4) -> void:
	set_type_variation(variation, base)
	for state: String in BUTTON_STATES:
		var style: StyleBox = get_stylebox(state, base).duplicate() as StyleBox
		_margins(style, insets)
		set_stylebox(state, variation, style)


func _navigation_glow() -> GradientTexture2D:
	var halo: Color = Color("c48c2a") if light else Color("ffbf30")
	var gradient: Gradient = Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.42, 1.0])
	gradient.colors = PackedColorArray([Color(halo, 0.33), Color(halo, 0.17), Color(halo, 0.0)])
	var texture: GradientTexture2D = GradientTexture2D.new()
	texture.width = 38
	texture.height = 34
	texture.gradient = gradient
	texture.fill = GradientTexture2D.FILL_RADIAL
	texture.fill_from = Vector2(0.5, 0.5)
	texture.fill_to = Vector2(1.0, 0.5)
	return texture


func _set_action_tone(variation: StringName, tone: Color, fill: Color = Color.TRANSPARENT) -> void:
	var base: StringName = &"KitLabeledIconButton"
	set_type_variation(variation, base)
	var filled: bool = fill.a > 0.0
	for state: String in BUTTON_STATES:
		if state == "disabled" and not filled:
			continue
		var surface: IndustrialStyleBox = get_stylebox(state, base).duplicate() as IndustrialStyleBox
		surface.rim = surface.rim.lerp(tone, 0.4)
		if filled:
			surface.face = fill
			if state == "hover":
				surface.face = fill.lightened(0.08)
			elif state == "disabled":
				surface.face = fill.lerp(Color("343940"), 0.35)
			surface.highlight = surface.face.lightened(0.12)
			if light:
				surface.rim = surface.face.lightened(0.28)
				surface.shadow = surface.face.darkened(0.18)
				surface.lower_edge = surface.face.darkened(0.48)
				surface.bevel_shading = 0.18
			var foreground: Color = Color("e2e8ec") if state == "disabled" else Color.WHITE
			var font_state: String = "font_color" if state == "normal" else "font_%s_color" % state
			set_color(font_state, variation, foreground)
			set_color("icon_%s_color" % state, variation, foreground)
		else:
			set_color("icon_%s_color" % state, variation, tone)
		set_stylebox(state, variation, surface)
	set_color("icon_focus_color", variation, Color.WHITE if filled else tone)
	if filled:
		set_color("font_focus_color", variation, Color.WHITE)


func _configure_components(log_well: StyleBox, toggle_empty: StyleBox, text: Color) -> void:
	set_type_variation(&"KitHeading", &"Heading")
	set_type_variation(&"KitFieldLabel", &"KitHeading")
	set_font_size("font_size", "KitFieldLabel", default_font_size)
	set_type_variation(&"KitCopyLabel", &"RichTextLabel")
	set_stylebox("normal", "KitCopyLabel", StyleBoxEmpty.new())
	set_stylebox("focus", "KitCopyLabel", StyleBoxEmpty.new())
	set_color("selection_color", "KitCopyLabel", Color("265e84"))
	set_color("font_selected_color", "KitCopyLabel", Color.WHITE)
	set_type_variation(&"KitHeroStatus", &"KitCopyLabel")
	set_font("normal_font", "KitHeroStatus", BOLD)
	set_font_size("normal_font_size", "KitHeroStatus", 20)
	set_type_variation(&"KitCopyCode", &"KitCopyLabel")
	set_color("default_color", "KitCopyCode", get_color("font_color", "Muted"))
	set_type_variation(&"KitMuted", &"Muted")
	_set_profile_badge(&"KitInvalidBadge", Color("4a2028"), Color("ee8491"), Color("ffdee2"))
	_set_profile_badge(&"KitActiveBadge", Color("183c32"), Color("70c69e"), Color("d1f6e2"))
	set_type_variation(&"KitWarningText", &"Label")
	set_color("font_color", "KitWarningText", get_color("log_warn", "App"))
	set_type_variation(&"KitNav", &"NavButton")
	set_type_variation(&"KitConnect", &"PowerButton")
	set_type_variation(&"KitDisconnect", &"DisconnectButton")
	_set_action_tone(&"KitSuccessAction", get_color("log_core", "App"), Color("245f48"))
	_set_action_tone(&"KitWarningAction", get_color("log_warn", "App"))
	_set_action_tone(&"KitErrorAction", get_color("log_error", "App"), Color("892d3a"))
	set_type_variation(&"KitStripValue", &"Label")
	set_color("font_color", "KitStripValue", text)
	set_type_variation(&"KitGlass", &"PanelContainer")
	var readout: StyleBox = log_well.duplicate() as StyleBox
	_margins(readout, Vector4(8, 6, 8, 6))
	set_stylebox("panel", "KitGlass", readout)
	set_type_variation(&"KitJournal", &"RichTextLabel")
	set_font_size("normal_font_size", "KitJournal", 13)
	set_type_variation(&"KitJournalContent", &"KitJournal")
	set_stylebox("normal", "KitJournalContent", StyleBoxEmpty.new())
	set_type_variation(&"KitScrollPanel", &"PanelContainer")
	set_stylebox("panel", "KitScrollPanel", log_well)
	set_type_variation(&"KitPanelViewport", &"ScrollContainer")
	set_constant("scrollbar_h_separation", "KitPanelViewport", 10)
	set_type_variation(&"KitSidebar", &"PanelContainer")
	var rail_color: Color = Color("d6d9d6") if light else Color("171c21")
	var sidebar: StyleBoxFlat = _flat(rail_color, 12, 14, 12, 12)
	sidebar.border_width_right = 1
	sidebar.border_color = Color("a6b0b8") if light else Color("3b454d")
	set_stylebox("panel", "KitSidebar", sidebar)
	set_type_variation(&"KitBarePanel", &"PanelContainer")
	set_stylebox("panel", "KitBarePanel", StyleBoxEmpty.new())
	set_type_variation(&"KitProgressTrack", &"PanelContainer")
	var progress_track: StyleBox = _metal(Color("171c21"), Color("43494f"), Color("7a6850"), Color("090c10"), 9, 0, Vector4(4, 4, 4, 4))
	progress_track.set("recessed", true)
	set_stylebox("panel", "KitProgressTrack", progress_track)
	set_type_variation(&"KitProgressBar", &"ProgressBar")
	var progress_fill: StyleBox = _metal(Color("b98219"), Color("e6b849"), Color("f1cb50"), Color("503609"), 5, 0, Vector4.ZERO)
	progress_fill.set("borderless", true)
	set_stylebox("background", "KitProgressBar", StyleBoxEmpty.new())
	set_stylebox("fill", "KitProgressBar", progress_fill)
	set_type_variation(&"KitProgressCaption", &"Label")
	set_font("font", "KitProgressCaption", BOLD)
	set_color("font_color", "KitProgressCaption", Color.WHITE)
	set_color("font_outline_color", "KitProgressCaption", Color("211609"))
	set_constant("outline_size", "KitProgressCaption", 2)
	set_type_variation(&"KitStatusWell", &"PanelContainer")
	var status_well: StyleBox = _metal(Color("171d21"), Color("283036"), Color("65727d"), Color("070a0c"), 7, 0, Vector4(10, 8, 10, 8))
	status_well.set("recessed", true)
	set_stylebox("panel", "KitStatusWell", status_well)
	set_type_variation(&"KitStatsWell", &"KitStatusWell")
	if light:
		set_stylebox("panel", "KitStatsWell", _flat(Color("f5f5f2"), 10, 8, 10, 8))
	set_type_variation(&"KitStatsZero", &"KitStripValue")
	set_color("font_color", "KitStatsZero", text if light else Color.WHITE)
	set_type_variation(&"KitStatusValue", &"KitStripValue")
	set_color("font_color", "KitStatusValue", Color("edf0f3"))
	set_type_variation(&"KitStatusCaption", &"KitStatusValue")
	set_color("font_color", "KitStatusCaption", Color("b9c3cc"))
	set_font_size("font_size", "KitStatusCaption", 12)
	set_type_variation(&"KitDesktopPage", &"ScrollContainer")
	var page_insets: StyleBoxEmpty = StyleBoxEmpty.new()
	_margins(page_insets, Vector4(16, 16, 16, 16))
	set_stylebox("panel", "KitDesktopPage", page_insets)
	set_type_variation(&"KitSwitch", &"Button")
	var switch: StyleBoxEmpty = toggle_empty.duplicate() as StyleBoxEmpty
	switch.content_margin_right = 62
	for state: String in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		set_stylebox(state, "KitSwitch", switch)
	_configure_page_slider()


func _configure_page_slider() -> void:
	set_type_variation(&"KitVerticalScale", &"VSlider")
	set_type_variation(&"KitTouchVerticalScale", &"KitVerticalScale")
	var rail: StyleBoxFlat = _flat(get_color("slot", "Industrial"), 3, 0, 3, 0)
	set_stylebox("slider", "KitVerticalScale", rail)
	var touch_rail: StyleBoxFlat = rail.duplicate() as StyleBoxFlat
	touch_rail.set_expand_margin(SIDE_LEFT, -10.0)
	touch_rail.set_expand_margin(SIDE_RIGHT, 10.0)
	set_stylebox("slider", "KitTouchVerticalScale", touch_rail)
	for slot: String in ["grabber_area", "grabber_area_highlight"]:
		set_stylebox(slot, "KitVerticalScale", StyleBoxEmpty.new())
	for icon: String in ["grabber", "grabber_highlight", "grabber_disabled"]:
		var thumb: Image = Image.create_empty(20, 48, false, Image.FORMAT_RGBA8)
		var steel: Color = get_color("steel", "Industrial")
		thumb.fill(get_color("slot", "Industrial"))
		thumb.fill_rect(Rect2i(1, 1, 18, 46), steel.lightened(0.25 if icon == "grabber_highlight" else 0.05))
		for y: int in [20, 24, 28]:
			thumb.fill_rect(Rect2i(5, y, 10, 1), steel.darkened(0.4))
			thumb.fill_rect(Rect2i(5, y + 1, 10, 1), steel.lightened(0.4))
		set_icon(icon, "KitVerticalScale", ImageTexture.create_from_image(thumb))
		var touch_thumb: Image = Image.create_empty(48, 48, false, Image.FORMAT_RGBA8)
		touch_thumb.blit_rect(thumb, Rect2i(0, 0, 20, 48), Vector2i(24, 0))
		set_icon(icon, "KitTouchVerticalScale", ImageTexture.create_from_image(touch_thumb))


func _set_profile_badge(variation: StringName, fill: Color, edge: Color, text: Color) -> void:
	var badge: StyleBoxFlat = _flat(fill, 6, 2, 6, 2)
	badge.set_corner_radius_all(4)
	badge.set_border_width_all(1)
	badge.border_color = edge
	set_type_variation(variation, &"Label")
	set_stylebox("normal", variation, badge)
	set_color("font_color", variation, text)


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
	if light and face.get_luminance() > 0.5:
		style.set("bevel_shading", 0.12)
		style.set("recess_shading", 0.15)
	elif light:
		style.set("lower_edge", shadow.darkened(0.39))
		style.set("recess_shading", 0.32)
	_margins(style, margins)
	return style


func _margins(style: StyleBox, margins: Vector4) -> void:
	style.content_margin_left = margins.x
	style.content_margin_top = margins.y
	style.content_margin_right = margins.z
	style.content_margin_bottom = margins.w
