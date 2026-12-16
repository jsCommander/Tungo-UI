class_name CheckValue extends HBoxContainer

# --- @onready ---

@onready var result: Label = %Result
@onready var spinner: Control = %Spinner

# --- Public ---

func present(text: String, pending: bool, detail: String = "") -> void:
	result.text = text
	result.tooltip_text = detail
	result.visible = not pending
	spinner.visible = pending
	spinner.accessibility_name = accessibility_name
