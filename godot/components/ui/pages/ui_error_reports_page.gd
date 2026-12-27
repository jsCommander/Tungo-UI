class_name ErrorReportsPage extends KitSection

# --- @onready ---

@onready var reports: KitSwitch = %Reports

# --- Lifecycle ---

func _ready() -> void:
	super._ready()
	reports.toggled.connect(SD.set_error_telemetry)
	SD.error_telemetry_changed.connect(_on_telemetry_changed)
	_on_telemetry_changed(SD.error_telemetry_enabled)

# --- Handlers ---

func _on_telemetry_changed(enabled: bool) -> void:
	reports.set_pressed_no_signal(enabled)
	reports.queue_redraw()
