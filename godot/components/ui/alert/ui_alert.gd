class_name AppAlert extends PanelContainer

# --- Signals ---

signal presentation_changed(active: bool)

# --- @onready ---

@onready var message_label: Label = %Message
@onready var code_label: Label = %Code
@onready var dismiss: Button = %Dismiss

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

func present(message: String, kind: Constants.AlertKind = Constants.AlertKind.INFO, dismissible: bool = true, code: int = Constants.ErrorCode.NONE) -> void:
	message_label.text = message
	error_code = code
	code_label.text = tr("Код: %s") % VpnPresentation.error_identifier(code) if code != Constants.ErrorCode.NONE else ""
	code_label.visible = code != Constants.ErrorCode.NONE
	visible = not message.is_empty()
	dismiss.visible = dismissible
	theme_type_variation = ["AlertInfo", "AlertSuccess", "AlertWarning", "AlertError"][kind]
	var severity: String = ["Информация", "Готово", "Предупреждение", "Ошибка"][kind]
	message_label.accessibility_name = tr(severity) + ": " + tr(message)
	presentation_changed.emit(visible)


func clear() -> void:
	message_label.text = ""
	error_code = Constants.ErrorCode.NONE
	code_label.text = ""
	code_label.hide()
	hide()
	presentation_changed.emit(false)
