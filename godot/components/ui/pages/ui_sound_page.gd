class_name SoundPage extends KitSection

# --- @onready ---

@onready var sfx_toggle: KitSwitch = %SfxToggle

# --- Lifecycle ---

func _ready() -> void:
	super._ready()
	sfx_toggle.toggled.connect(_on_sfx_toggled)
	SD.sfx_mute_changed.connect(_on_sfx_mute_changed)
	_on_sfx_mute_changed(SD.sfx_muted)

# --- Handlers ---

func _on_sfx_toggled(enabled: bool) -> void:
	SD.set_sfx_muted(not enabled)


func _on_sfx_mute_changed(muted: bool) -> void:
	sfx_toggle.set_pressed_no_signal(not muted)
	sfx_toggle.queue_redraw()
