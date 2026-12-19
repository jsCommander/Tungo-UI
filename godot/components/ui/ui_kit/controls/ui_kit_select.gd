@tool
class_name KitSelect extends Button

# --- Constants ---

const POPUP_GAP: float = 6.0
const TOUCH_SCROLL_THRESHOLD: float = 8.0

# --- Signals ---

signal item_selected(index: int)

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
var _ids: Array[int] = []
var _pressed_option: int = -1
var _touch_travel: float = 0.0

# --- Lifecycle ---

func _ready() -> void:
	custom_minimum_size.y = KitControlSize.HEIGHTS[control_size]
	if Engine.is_editor_hint():
		return
	pressed.connect(_on_open_choices, CONNECT_DEFERRED)
	choices.item_clicked.connect(_on_choice_clicked)
	choices.item_activated.connect(_on_choice_activated)
	choices.gui_input.connect(_on_choices_input)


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
	SB.sfx_play_requested.emit(Constants.Sfx.BUTTON, 0.03, 0.26)
	_pressed_option = -1
	choices.remove_theme_stylebox_override("selected_focus")
	var gold: Color = choices.get_theme_color("choice_color")
	for index: int in choices.item_count:
		choices.set_item_custom_fg_color(index, gold if index == selected else Color())
	choices.select(maxi(0, selected))
	var screen: Transform2D = get_screen_transform()
	var scale_factor: float = screen.get_scale().x
	var width: int = ceili(size.x * scale_factor)
	var row_height: float = maxf(choices.fixed_icon_size.y, choices.get_theme_font("font").get_height(choices.get_theme_font_size("font_size")))
	row_height += choices.get_theme_constant("v_separation")
	var margins: float = choices.get_theme_stylebox("panel").get_minimum_size().y
	var height: float = (row_height * mini(choices.item_count, 7) + margins) * scale_factor
	choices_popup.content_scale_factor = scale_factor
	var anchor: Vector2i = Vector2i(screen.origin + Vector2(0, (size.y + POPUP_GAP) * screen.get_scale().y))
	choices_popup.popup(Rect2i(anchor, Vector2i(width, ceili(height))))
	choices.grab_focus()
	choices.ensure_current_is_visible()


func _on_choice_clicked(index: int, _position: Vector2, mouse_button: int) -> void:
	if mouse_button == MOUSE_BUTTON_LEFT:
		choices.remove_theme_stylebox_override("selected_focus")
		_pressed_option = index
		_touch_travel = 0.0


func _on_choices_input(event: InputEvent) -> void:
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
	choices_popup.hide()
	grab_focus()
	if index != selected:
		select(index)
		item_selected.emit(index)


# --- Public ---

func add_item(label: String, id: int = -1) -> void:
	var index: int = choices.add_item(label)
	_ids.append(index if id == -1 else id)
	if selected == -1:
		select(index)
	update_minimum_size()


func clear() -> void:
	choices_popup.hide()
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
