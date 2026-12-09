class_name RoutingAppRow extends VBoxContainer

# --- Signals ---

signal bypass_requested(package_id: String, bypass: bool)
signal reset_requested(package_id: String)

# --- @onready ---

@onready var app_icon: TextureRect = %AppIcon
@onready var app_name: Label = %AppName
@onready var note: Label = %Note
@onready var bypass: CheckBox = %Bypass
@onready var actions: MenuButton = %Actions

# --- State ---

var package_id: String = ""

# --- Lifecycle ---

func _ready() -> void:
	bypass.toggled.connect(_on_bypass_toggled)
	actions.get_popup().add_item("Сбросить личное правило", 0)
	actions.get_popup().id_pressed.connect(_on_action_selected)

# --- Handlers ---

func _on_bypass_toggled(enabled: bool) -> void:
	bypass_requested.emit(package_id, enabled)


func _on_action_selected(_id: int) -> void:
	reset_requested.emit(package_id)

# --- Public ---

func configure(app: RoutingApp, chosen: bool, legacy_override: bool, editable: bool, explanation: String) -> void:
	package_id = app.package_id
	app_name.text = app.name
	tooltip_text = app.package_id
	bypass.accessibility_name = app.name + " — своё исключение из VPN"
	app_icon.texture = app.icon
	app_icon.visible = app.icon != null
	note.text = explanation
	note.visible = not explanation.is_empty()
	bypass.set_pressed_no_signal(chosen)
	bypass.disabled = not editable
	actions.visible = legacy_override
	actions.disabled = not editable
