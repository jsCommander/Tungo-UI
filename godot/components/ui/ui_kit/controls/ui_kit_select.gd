@tool
class_name KitSelect extends Button

# --- Constants ---

const LAYOUT: Script = preload("res://components/ui/ui_kit/controls/ui_kit_layout.gd")
const POPUP_BOTTOM_BAR_GROUP: StringName = &"kit_popup_bottom_bar"
const POPUP_GAP: float = 6.0
const MIN_POPUP_ROWS: int = 2
const TOUCH_SCROLL_THRESHOLD: float = 8.0

# --- Signals ---

signal item_selected(index: int)
signal inline_choices_requested
signal inline_choices_closed

# --- Exports ---

@export var control_size: KitControlSize.Size = KitControlSize.Size.MEDIUM:
	set(value):
		control_size = value
		custom_minimum_size.y = KitControlSize.HEIGHTS[value]
@export var fit_to_longest_item: bool = false:
	set(value):
		fit_to_longest_item = value
		update_minimum_size()

# --- @onready ---

@onready var choices_popup: PopupPanel = %ChoicesPopup
@onready var choices: ItemList = %Choices

# --- State ---

var selected: int = -1
var item_count: int:
	get:
		return choices.item_count
var popup_top_limit: Control
var popup_bottom_limit: Control
var _ids: Array[int] = []
var _pressed_option: int = -1
var _touch_travel: float = 0.0

# --- Lifecycle ---

func _ready() -> void:
	custom_minimum_size.y = KitControlSize.HEIGHTS[control_size]
	if Engine.is_editor_hint():
		return
	choices.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	pressed.connect(_on_open_choices, CONNECT_DEFERRED)
	choices.item_clicked.connect(_on_choice_clicked)
	choices.item_activated.connect(_on_choice_activated)
	choices.gui_input.connect(_on_choices_input)
	get_viewport().size_changed.connect(_close_choices)


func _draw() -> void:
	var arrow: Texture2D = get_theme_icon("arrow", "OptionButton")
	var inset: float = get_theme_constant("arrow_margin", "OptionButton")
	var location: Vector2 = Vector2(size.x - inset - arrow.get_width(), (size.y - arrow.get_height()) * 0.5)
	if is_layout_rtl():
		location.x = inset
	draw_texture(arrow, location, get_theme_color("font_disabled_color") if disabled else get_theme_color("font_color"))


func _get_minimum_size() -> Vector2:
	if not fit_to_longest_item or not is_instance_valid(choices):
		return Vector2.ZERO
	var font: Font = get_theme_font("font")
	var font_size: int = get_theme_font_size("font_size")
	var width: float = 0.0
	for index: int in choices.item_count:
		width = maxf(width, font.get_string_size(atr(choices.get_item_text(index)), HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
	return Vector2(width + get_theme_stylebox("normal").get_minimum_size().x, 0)


# --- Handlers ---

func _on_open_choices() -> void:
	if not is_visible_in_tree() or disabled or choices.item_count == 0:
		return
	if choices.get_parent() != choices_popup:
		_close_choices()
		return
	SB.sfx_play_requested.emit(Constants.Sfx.BUTTON, 0.03, 0.26)
	_pressed_option = -1
	choices.remove_theme_stylebox_override("selected_focus")
	var gold: Color = choices.get_theme_color("choice_color")
	for index: int in choices.item_count:
		choices.set_item_custom_fg_color(index, gold if index == selected else Color())
	choices.select(maxi(0, selected))
	var screen: Transform2D = get_screen_transform()
	var scale: Vector2 = screen.get_scale()
	var panel: StyleBox = get_theme_stylebox("panel", "KitSelectOptions")
	var insets: float = panel.get_minimum_size().y
	var rect: Rect2i = _popup_rect(screen, insets)
	var minimum_height: float = _choice_row_height() * mini(MIN_POPUP_ROWS, choices.item_count) + insets
	if rect.size.y < ceili(minimum_height * scale.y) \
			and inline_choices_requested.has_connections():
		inline_choices_requested.emit()
		return
	if not rect.has_area():
		return
	choices_popup.add_theme_stylebox_override("panel", panel)
	choices_popup.content_scale_factor = scale.x
	choices_popup.popup(rect)
	choices.grab_focus()
	choices.ensure_current_is_visible()


func _on_choice_clicked(index: int, _position: Vector2, mouse_button: int) -> void:
	if mouse_button == MOUSE_BUTTON_LEFT:
		choices.remove_theme_stylebox_override("selected_focus")
		_pressed_option = index
		_touch_travel = 0.0


func _on_choices_input(event: InputEvent) -> void:
	if choices.get_parent() != choices_popup and event.is_action_pressed("ui_cancel"):
		choices.accept_event()
		_close_choices()
		grab_focus()
		return
	if event is InputEventKey and event.is_pressed():
		choices.add_theme_stylebox_override("selected_focus", choices.get_theme_stylebox("cursor"))
		return
	if _pressed_option < 0:
		return
	var motion: InputEventMouseMotion = event as InputEventMouseMotion
	if motion != null and motion.device == InputEvent.DEVICE_ID_EMULATION:
		_touch_travel += absf(motion.relative.y)
		if _touch_travel >= TOUCH_SCROLL_THRESHOLD:
			choices.get_v_scroll_bar().value -= motion.relative.y
	var button: InputEventMouseButton = event as InputEventMouseButton
	if button != null and button.button_index == MOUSE_BUTTON_LEFT and not button.pressed:
		var index: int = _pressed_option
		_pressed_option = -1
		if _touch_travel < TOUCH_SCROLL_THRESHOLD and index == choices.get_item_at_position(button.position, true):
			_on_choice_activated(index)


func _on_choice_activated(index: int) -> void:
	_close_choices()
	grab_focus()
	if index != selected:
		select(index)
		item_selected.emit(index)


# --- Public ---

func show_inline_choices(host: PanelContainer, available_height: float) -> void:
	var row_height: float = _choice_row_height()
	var panel: StyleBox = get_theme_stylebox("panel", "KitSelectOptions")
	var content_height: float = maxf(0.0, available_height - panel.get_minimum_size().y)
	var rows: int = clampi(LAYOUT.rows_that_fit(content_height, row_height, 0.0), 1, choices.item_count)
	host.add_theme_stylebox_override("panel", panel)
	host.show()
	choices.custom_minimum_size.y = minf(content_height, rows * row_height)
	choices.reparent(host, false)
	choices.grab_focus()
	choices.ensure_current_is_visible()


func add_item(label: String, id: int = -1, hint: String = "") -> void:
	var index: int = choices.add_item(label)
	# ItemList otherwise falls back to repeating the option text on hover.
	choices.set_item_tooltip_enabled(index, not hint.is_empty())
	if not hint.is_empty():
		choices.set_item_tooltip(index, hint)
	_ids.append(index if id == -1 else id)
	if selected == -1:
		select(index)
	update_minimum_size()


func clear() -> void:
	_close_choices()
	choices.clear()
	_ids.clear()
	select(-1)
	update_minimum_size()


func get_item_index(id: int) -> int:
	return _ids.find(id)


func get_item_text(index: int) -> String:
	return choices.get_item_text(index)


func get_item_id(index: int) -> int:
	return _ids[index]


func get_selected_id() -> int:
	return -1 if selected < 0 else get_item_id(selected)


func select(index: int) -> void:
	selected = index
	text = "" if index < 0 else choices.get_item_text(index)
	icon = null if index < 0 else choices.get_item_icon(index)


func set_item_icon(index: int, texture: Texture2D) -> void:
	choices.set_item_icon(index, texture)
	if selected == index:
		icon = texture

# --- Private ---

func _popup_rect(screen: Transform2D, vertical_insets: float) -> Rect2i:
	var anchor: Rect2 = screen * Rect2(Vector2.ZERO, size)
	# Embedded popups use logical viewport coordinates; native ones use screen pixels.
	var to_popup: Transform2D = screen * get_global_transform_with_canvas().affine_inverse()
	var usable_screen: Rect2 = Rect2()
	if not get_viewport().gui_embed_subwindows:
		usable_screen = Rect2(DisplayServer.screen_get_usable_rect(get_window().current_screen))
	var bounds: Rect2 = LAYOUT.visible_area(get_viewport_rect(), to_popup, usable_screen)
	if not bounds.has_area():
		return Rect2i()
	var scale_y: float = screen.get_scale().y
	var gap: float = POPUP_GAP * scale_y
	var top: float = bounds.position.y
	var bottom: float = bounds.end.y
	var bottom_bar: Control = get_tree().get_first_node_in_group(POPUP_BOTTOM_BAR_GROUP) as Control
	if is_instance_valid(bottom_bar) and bottom_bar.get_viewport() == get_viewport() and bottom_bar.is_visible_in_tree():
		bottom = minf(bottom, bottom_bar.get_screen_transform().origin.y)
	if is_instance_valid(popup_top_limit) and popup_top_limit.is_visible_in_tree():
		var limit: Rect2 = popup_top_limit.get_screen_transform() * Rect2(Vector2.ZERO, popup_top_limit.size)
		top = maxf(top, limit.end.y)
	if is_instance_valid(popup_bottom_limit) and popup_bottom_limit.is_visible_in_tree():
		var limit: Rect2 = popup_bottom_limit.get_screen_transform() * Rect2(Vector2.ZERO, popup_bottom_limit.size)
		bottom = minf(bottom, limit.position.y)
	var below: int = ceili(anchor.end.y + gap)
	var above: int = floori(minf(anchor.position.y, bottom) - gap)
	var room_below: int = maxi(0, floori(bottom - gap) - below)
	var room_above: int = maxi(0, above - ceili(top + gap))
	var row_height: float = _choice_row_height() * scale_y
	var insets: float = vertical_insets * scale_y
	var rows: int = choices.item_count
	var rows_below: int = LAYOUT.rows_that_fit(room_below, row_height, insets)
	var rows_above: int = LAYOUT.rows_that_fit(room_above, row_height, insets)
	var open_down: bool = rows_below >= rows or (rows_above < rows and rows_below >= rows_above)
	var visible_rows: int = clampi(rows_below if open_down else rows_above, 1, rows)
	var height: int = mini(ceili(row_height * visible_rows + insets), room_below if open_down else room_above)
	var left: int = ceili(bounds.position.x)
	var right: int = floori(bounds.end.x)
	var width: int = mini(ceili(anchor.size.x), maxi(0, right - left))
	var x: int = clampi(roundi(anchor.position.x), left, maxi(left, right - width))
	return Rect2i(x, below if open_down else above - height, width, height)


func _choice_row_height() -> float:
	var row_height: float = maxf(choices.fixed_icon_size.y, choices.get_theme_font("font").get_height(choices.get_theme_font_size("font_size")))
	return row_height + choices.get_theme_constant("v_separation")


func _close_choices() -> void:
	choices_popup.hide()
	var host: Node = choices.get_parent()
	if host != choices_popup:
		choices.custom_minimum_size.y = 0.0
		choices.reparent(choices_popup, false)
		(host as PanelContainer).hide()
		inline_choices_closed.emit()
