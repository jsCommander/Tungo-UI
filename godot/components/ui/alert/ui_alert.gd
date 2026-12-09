class_name AppAlert extends PanelContainer

# --- Signals ---

signal presentation_changed(active: bool)

# --- @onready ---

@onready var indicator: Label = %Indicator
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
	indicator.text = ["i", "✓", "!", "!"][kind]
	indicator.tooltip_text = ["Информация", "Готово", "Предупреждение", "Ошибка"][kind]
	message_label.accessibility_name = indicator.tooltip_text + ": " + message
	presentation_changed.emit(visible)


func clear() -> void:
	message_label.text = ""
	hide()
	presentation_changed.emit(false)
