extends BaseDialog

# --- @onready ---

@onready var name_field: LineEdit = %ProfileName
@onready var content: TextEdit = %Content
@onready var clipboard_button: Button = %Clipboard
@onready var file_button: Button = %File
@onready var manual_button: Button = %Manual
@onready var import_button: Button = %Import
@onready var cancel_button: Button = %Cancel
@onready var file_dialog: FileDialog = %FilePicker
@onready var error_label: Label = %Error

# --- Lifecycle ---

func _ready() -> void:
	clipboard_button.pressed.connect(_on_clipboard)
	file_button.pressed.connect(_on_file)
	manual_button.pressed.connect(_on_manual)
	import_button.pressed.connect(_on_import)
	cancel_button.pressed.connect(_on_cancel)
	file_dialog.file_selected.connect(_on_file_selected)
	SB.operation_finished.connect(_on_operation_finished)

# --- Handlers ---

func _on_clipboard() -> void:
	var text: String = DisplayServer.clipboard_get()
	if text.is_empty():
		error_label.text = "В буфере обмена нет JSON-конфигурации."
		return
	_set_pending(true)
	SB.profile_import_requested.emit(text, name_field.text)


func _on_file() -> void:
	file_dialog.popup_centered()


func _on_manual() -> void:
	content.visible = true
	import_button.visible = true
	content.grab_focus()


func _on_import() -> void:
	_set_pending(true)
	SB.profile_import_requested.emit(content.text, name_field.text)


func _on_cancel() -> void:
	content.clear()
	close_dialog({})


func _on_file_selected(path: String) -> void:
	_set_pending(true)
	SB.profile_file_requested.emit(path, name_field.text)


func _on_operation_finished(message: String) -> void:
	_set_pending(false)
	if message.is_empty():
		content.clear()
		close_dialog({"imported": true})
	else:
		error_label.text = message

# --- Private ---

func _set_pending(pending: bool) -> void:
	import_button.disabled = pending
	clipboard_button.disabled = pending
	file_button.disabled = pending
	manual_button.disabled = pending
