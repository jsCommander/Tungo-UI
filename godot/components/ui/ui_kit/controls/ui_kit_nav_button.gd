@tool
class_name KitNavButton extends Button

# --- Exports ---

@export var section_icon: Texture2D

# --- Lifecycle ---

func _ready() -> void:
	expand_icon = section_icon != null
	theme_changed.connect(_refresh_indicator)
	toggled.connect(_on_toggled)
	if not Engine.is_editor_hint():
		pressed.connect(SB.sfx_play_requested.emit.bind(Constants.Sfx.BUTTON, 0.03, 0.26))
	_refresh_indicator()


# --- Handlers ---

func _on_toggled(_pressed: bool) -> void:
	_refresh_indicator()


# --- Public ---

func apply_density(density: Constants.UiDensity) -> void:
	var compact: bool = density == Constants.UiDensity.COMPACT
	theme_type_variation = &"KitLabeledToggleButton" if compact else &"KitNav"


func set_current(current: bool) -> void:
	set_pressed_no_signal(current)
	_refresh_indicator()


# --- Private ---

func _refresh_indicator() -> void:
	var next_icon: Texture2D = section_icon if section_icon != null else get_theme_icon(&"lamp_on" if button_pressed else &"lamp_off", &"KitNav")
	if icon != next_icon:
		icon = next_icon
