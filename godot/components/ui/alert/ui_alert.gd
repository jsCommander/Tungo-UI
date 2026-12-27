class_name AppAlert extends PanelContainer

# --- Signals ---

signal presentation_changed(active: bool)

# --- @onready ---

@onready var message_label: KitCopyLabel = %Message
@onready var code_label: KitCopyLabel = %Code
@onready var dismiss: Button = %Dismiss
@onready var open_action: Button = %OpenAction

# --- State ---

var error_code: int

# --- Lifecycle ---

func _ready() -> void:
	dismiss.pressed.connect(_on_dismiss_pressed)

# --- Handlers ---

func _on_dismiss_pressed() -> void:
	SB.sfx_play_requested.emit(Constants.Sfx.BUTTON, 0.03, 0.26)
	clear()

# --- Public ---

func present(message: String, kind: Constants.AlertKind = Constants.AlertKind.INFO, dismissible: bool = true, code: int = Constants.ErrorCode.NONE, action_name: String = "") -> void:
	open_action.visible = not action_name.is_empty()
	open_action.accessibility_name = action_name
	message_label.custom_minimum_size.y = 52.0 if open_action.visible else 0.0
	message_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER if open_action.visible else VERTICAL_ALIGNMENT_TOP
	message_label.text = message
	message_label.set_selectable(kind in [Constants.AlertKind.WARNING, Constants.AlertKind.ERROR])
	error_code = code
	var identifier: String = VpnPresentation.error_identifier(code) if code != Constants.ErrorCode.NONE else ""
	code_label.text = tr("Код: %s") % identifier if not identifier.is_empty() else ""
	code_label.visible = code != Constants.ErrorCode.NONE
	visible = not message.is_empty()
	dismiss.visible = dismissible
	theme_type_variation = ["AlertInfo", "AlertSuccess", "AlertWarning", "AlertError"][kind]
	var severity: String = ["Информация", "Готово", "Предупреждение", "Ошибка"][kind]
	message_label.accessibility_name = tr(severity) + ": " + tr(message)
	presentation_changed.emit(visible)


func clear() -> void:
	open_action.hide()
	message_label.text = ""
	error_code = Constants.ErrorCode.NONE
	code_label.text = ""
	code_label.hide()
	hide()
	presentation_changed.emit(false)
