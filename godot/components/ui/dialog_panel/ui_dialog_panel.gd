extends KitSection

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

# --- Private ---

func _fit() -> void:
	var available: Vector2 = get_viewport_rect().size - Vector2(32, 32)
	scroll_lane.apply_density(Constants.density_for_width(available.x + 32.0))
	var margins: Vector2 = get_theme_stylebox("panel").get_minimum_size()
	var desired: Vector2 = Vector2(minf(preferred_width, available.x), minf(contents.get_combined_minimum_size().y + margins.y, available.y))
	if custom_minimum_size != desired:
		custom_minimum_size = desired
