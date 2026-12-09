extends IndustrialPanel

# --- Exports ---

@export var preferred_width: float = 620.0

# --- @onready ---

@onready var contents: VBoxContainer = %Column

# --- Lifecycle ---

func _ready() -> void:
	super._ready()
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	add_child(scroll)
	contents.reparent(scroll, false)
	contents.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	get_viewport().size_changed.connect(_on_layout_changed)
	contents.minimum_size_changed.connect(_on_layout_changed)
	_fit.call_deferred()

# --- Handlers ---

func _on_layout_changed() -> void:
	_fit.call_deferred()

# --- Private ---

func _fit() -> void:
	var available: Vector2 = get_viewport_rect().size - Vector2(32, 32)
	var margins: Vector2 = get_theme_stylebox("panel").get_minimum_size()
	var desired: Vector2 = Vector2(minf(preferred_width, available.x), minf(contents.get_combined_minimum_size().y + margins.y, available.y))
	if custom_minimum_size != desired:
		custom_minimum_size = desired
