class_name RoutingPage extends VBoxContainer

# --- Signals ---

signal back_requested

# --- @onready ---

@onready var back: Button = %Back
@onready var app_rules: Control = %AppRules
@onready var preset_toggle: KitSwitch = %PresetToggle
@onready var ip_route_toggle: KitSwitch = %IPRouteToggle
@onready var feedback: VBoxContainer = %Feedback
@onready var status: AppAlert = %RoutingStatus
@onready var reset_button: Button = %ResetRouting

# --- State ---

var _view: VpnView = VpnView.new()
var _saving: bool = false
var _progress_delay: Timer = Timer.new()
var _show_progress: bool = false

# --- Lifecycle ---

func _ready() -> void:
	_progress_delay.one_shot = true
	_progress_delay.wait_time = 0.4
	_progress_delay.timeout.connect(_on_progress_delay)
	add_child(_progress_delay)
	back.pressed.connect(back_requested.emit)
	preset_toggle.toggled.connect(_on_preset_toggled)
	ip_route_toggle.toggled.connect(_on_ip_route_toggled)
	reset_button.pressed.connect(_on_reset_routing)
	SB.routing_saved.connect(_on_routing_saved)
	_render()

# --- Handlers ---

func _on_preset_toggled(enabled: bool) -> void:
	var next: AppRoutingSettings = _view.routing.settings.copy()
	next.ru_preset = enabled
	_save(next)


func _on_ip_route_toggled(enabled: bool) -> void:
	var next: AppRoutingSettings = _view.routing.settings.copy()
	next.ip_route_preset = enabled
	_save(next)


func _on_reset_routing() -> void:
	var next: AppRoutingSettings = AppRoutingSettings.new()
	next.revision = _view.routing.settings.revision
	_save(next, true)

func _on_routing_saved(_message: String) -> void:
	_saving = false
	_render()


func _on_progress_delay() -> void:
	_show_progress = true
	_render()

# --- Public ---

func present(view: VpnView) -> void:
	_view = view
	_render()

# --- Private ---

func _save(settings: AppRoutingSettings, reset: bool = false) -> void:
	_saving = true
	_render()
	SB.routing_requested.emit(settings, reset)


func _render() -> void:
	var routing: AppRoutingView = _view.routing
	var editable: bool = _view.synchronized and routing.error == null and not _saving
	app_rules.visible = routing.supported
	if not _saving:
		preset_toggle.set_pressed_no_signal(routing.settings.ru_preset)
		ip_route_toggle.set_pressed_no_signal(routing.settings.ip_route_preset)
	preset_toggle.disabled = not editable or not routing.supported
	ip_route_toggle.disabled = not editable
	reset_button.visible = routing.error != null
	reset_button.disabled = not _view.synchronized or _saving
	if not routing.pending:
		_progress_delay.stop()
		_show_progress = false
	elif not _show_progress and _progress_delay.is_stopped():
		_progress_delay.start()
	var message: String = ""
	var code: int = Constants.ErrorCode.NONE
	var kind: Constants.AlertKind = Constants.AlertKind.INFO
	if not _view.synchronized and not _view.sync_message.is_empty():
		message = _view.sync_message
		code = VpnPresentation.connection_error_code(_view)
		kind = Constants.AlertKind.WARNING
	elif not _view.received:
		message = "Загружаем настройки…"
	elif routing.error != null:
		code = routing.error.code
		message = VpnPresentation.error_message(code)
		kind = Constants.AlertKind.ERROR
	elif _view.snapshot.state == Constants.ConnectionState.ERROR and _view.snapshot.last_error != null:
		code = _view.snapshot.last_error.code
		message = tr("VPN не подключён. %s") % VpnPresentation.error_message(code)
		kind = Constants.AlertKind.ERROR
	elif _show_progress and routing.pending:
		message = "Применяем изменения…"
	status.present(message, kind, false, code)
	feedback.visible = status.visible or reset_button.visible
