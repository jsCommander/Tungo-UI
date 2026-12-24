class_name KitPageScroll extends HBoxContainer

# --- Signals ---

signal manual_scroll

# --- Exports ---

@export var viewport: ScrollContainer
@export var slider: VSlider
@export var show_compact_slider: bool = true

# --- State ---

var _show_slider: bool = true

# --- Lifecycle ---

func _ready() -> void:
	var bar: VScrollBar = viewport.get_v_scroll_bar()
	bar.changed.connect(_sync)
	bar.value_changed.connect(_on_position_changed)
	slider.value_changed.connect(_on_slider_changed)
	slider.gui_input.connect(_on_slider_input)
	_sync.call_deferred()


# --- Handlers ---

func _on_position_changed(_value: float) -> void:
	_sync()


func _on_slider_changed(value: float) -> void:
	manual_scroll.emit()
	viewport.scroll_vertical = roundi(slider.max_value - value)


func _on_slider_input(event: InputEvent) -> void:
	var mouse: InputEventMouseButton = event as InputEventMouseButton
	if mouse == null or not mouse.pressed:
		return
	match mouse.button_index:
		MOUSE_BUTTON_WHEEL_UP:
			manual_scroll.emit()
			viewport.scroll_vertical -= roundi(48.0 * mouse.factor)
			slider.accept_event()
		MOUSE_BUTTON_WHEEL_DOWN:
			manual_scroll.emit()
			viewport.scroll_vertical += roundi(48.0 * mouse.factor)
			slider.accept_event()


# --- Public ---

func set_enabled(enabled: bool) -> void:
	viewport.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER if enabled else ScrollContainer.SCROLL_MODE_DISABLED
	if not enabled:
		viewport.scroll_vertical = 0
	_sync()


func apply_density(density: Constants.UiDensity) -> void:
	var compact: bool = density == Constants.UiDensity.COMPACT
	_show_slider = not compact or show_compact_slider
	slider.theme_type_variation = &"KitTouchVerticalScale" if compact else &"KitVerticalScale"
	slider.custom_minimum_size.x = 48.0 if compact else 24.0
	_sync()


# --- Private ---

func _sync() -> void:
	var bar: VScrollBar = viewport.get_v_scroll_bar()
	var limit: float = maxf(0.0, bar.max_value - bar.page)
	slider.set_block_signals(true)
	slider.max_value = limit
	slider.set_value_no_signal(limit - bar.value)
	slider.set_block_signals(false)
	slider.visible = _show_slider and viewport.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED and limit > 0.0
