class_name AppAlert extends PanelContainer

# --- Signals ---

signal presentation_changed(active: bool)

# --- @onready ---

@onready var message_label: Label = %Message
@onready var dismiss: Button = %Dismiss

# --- Lifecycle ---

func _ready() -> void:
	dismiss.pressed.connect(clear)

# --- Public ---

func present(message: String, kind: Constants.AlertKind = Constants.AlertKind.INFO, dismissible: bool = true) -> void:
	message_label.text = message
	visible = not message.is_empty()
	dismiss.visible = dismissible
	theme_type_variation = ["AlertInfo", "AlertSuccess", "AlertWarning", "AlertError"][kind]
	var severity: String = ["Информация", "Готово", "Предупреждение", "Ошибка"][kind]
	message_label.accessibility_name = severity + ": " + message
	presentation_changed.emit(visible)


func clear() -> void:
	message_label.text = ""
	hide()
	presentation_changed.emit(false)
