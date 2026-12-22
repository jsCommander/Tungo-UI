class_name DialogPanel extends KitSection

# --- Constants ---

const VIEWPORT_INSETS: Vector2 = Vector2(32, 32)

# --- Exports ---

@export var preferred_width: float = 620.0

# --- @onready ---

@onready var contents: VBoxContainer = %Column
@onready var scroll_lane: KitPageScroll = %ScrollLane

# --- Lifecycle ---

func _ready() -> void:
	theme_type_variation = &"KitDialog"
	content_padding = Vector4(16, 16, 16, 16)
	super._ready()
	get_viewport().size_changed.connect(_on_layout_changed)
	contents.minimum_size_changed.connect(_on_layout_changed)
	contents.resized.connect(_on_layout_changed)
	scroll_lane.viewport.get_v_scroll_bar().changed.connect(_on_layout_changed)
	_fit.call_deferred()

# --- Handlers ---

func _on_layout_changed() -> void:
	_fit.call_deferred()

# --- Public ---

func spare_content_height() -> float:
	var margins: Vector2 = get_theme_stylebox("panel").get_minimum_size()
	return get_viewport_rect().size.y - VIEWPORT_INSETS.y - margins.y - contents.get_combined_minimum_size().y

# --- Private ---

func _fit() -> void:
	if not is_inside_tree():
		return
	var available: Vector2 = get_viewport_rect().size - VIEWPORT_INSETS
	scroll_lane.apply_density(Constants.density_for_width(get_viewport_rect().size.x))
	var margins: Vector2 = get_theme_stylebox("panel").get_minimum_size()
	var content_height: float = contents.get_combined_minimum_size().y + margins.y
	var needs_scroll: bool = content_height > available.y
	# A scrollbar needed only during relayout can change the width of wrapped labels again.
	if needs_scroll != (scroll_lane.viewport.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED):
		scroll_lane.set_enabled(needs_scroll)
	var desired: Vector2 = Vector2(minf(preferred_width, available.x), minf(content_height, available.y))
	if custom_minimum_size != desired:
		custom_minimum_size = desired
