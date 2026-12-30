class_name RoutingPage extends VBoxContainer

# --- Signals ---

signal back_requested

# --- @onready ---

@onready var back: Button = %Back
@onready var app_rules: Control = %AppRules
@onready var preset_toggle: KitSwitch = %PresetToggle
@onready var ip_route_toggle: KitSwitch = %IPRouteToggle
@onready var reset_button: Button = %ResetRouting

# --- State ---

var _view: VpnView = VpnView.new()
var _saving: bool = false

# --- Lifecycle ---

func _ready() -> void:
	back.pressed.connect(back_requested.emit)
	preset_toggle.toggled.connect(_on_preset_toggled)
	ip_route_toggle.toggled.connect(_on_ip_route_toggled)
	reset_button.pressed.connect(_on_reset_routing)
	SB.routing_saving_changed.connect(_on_saving_changed)
	_render()

# --- Handlers ---

func _on_preset_toggled(enabled: bool) -> void:
	var next: AppRoutingSettings = _view.routing.settings.copy()
	next.ru_preset = enabled
	SB.routing_requested.emit(next, false)


func _on_ip_route_toggled(enabled: bool) -> void:
	var next: AppRoutingSettings = _view.routing.settings.copy()
	next.ip_route_preset = enabled
	SB.routing_requested.emit(next, false)


func _on_reset_routing() -> void:
	SB.routing_requested.emit(_view.routing.settings.copy(), true)


func _on_saving_changed(saving: bool) -> void:
	_saving = saving
	_render()

# --- Public ---

func present(view: VpnView) -> void:
	_view = view
	_render()

# --- Private ---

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
