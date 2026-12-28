class_name ErrorReportsPage extends KitSection

# --- @onready ---

@onready var reports: KitSwitch = %Reports
@onready var pending: Label = %Pending
@onready var delivered: Label = %Delivered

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

# --- Public ---

func present(view: VpnView) -> void:
	reports.disabled = not view.synchronized
	var available: bool = view.synchronized and view.reports_pending >= 0 and view.reports_delivered >= 0
	pending.text = str(view.reports_pending) if available else "—"
	delivered.text = str(view.reports_delivered) if available else "—"
