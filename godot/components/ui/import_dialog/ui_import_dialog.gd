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
@onready var error_label: KitCopyLabel = %Error
@onready var panel: KitSection = %Panel
@onready var description: Label = %Description

# --- State ---

var _profile: ProfileInfo
var _pending: bool = false

# --- Lifecycle ---

func _ready() -> void:
	clipboard_button.pressed.connect(_on_clipboard)
	file_button.pressed.connect(_on_file)
	manual_button.pressed.connect(_on_manual)
	import_button.pressed.connect(_on_import)
	cancel_button.pressed.connect(_on_cancel)
	file_dialog.file_selected.connect(_on_file_selected)
	SB.profile_import_finished.connect(_on_profile_import_finished)
	SB.profile_update_finished.connect(_on_profile_update_finished)


func _unhandled_key_input(event: InputEvent) -> void:
	if _profile != null and _pending and event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		return
	super._unhandled_key_input(event)

# --- Handlers ---

func _on_clipboard() -> void:
	var text: String = DisplayServer.clipboard_get()
	if text.is_empty():
		_show_result("В буфере обмена нет JSON-конфигурации.")
		return
	_set_pending(true)
	SB.profile_import_requested.emit(text, name_field.text, get_instance_id())


func _on_file() -> void:
	file_dialog.popup_centered()


func _on_manual() -> void:
	content.visible = true
	import_button.visible = true
	content.grab_focus()


func _on_import() -> void:
	_set_pending(true)
	if _profile == null:
		SB.profile_import_requested.emit(content.text, name_field.text, get_instance_id())
	else:
		SB.profile_update_requested.emit(_profile.id, name_field.text, content.text.strip_edges())


func _on_cancel() -> void:
	content.clear()
	close_dialog({})


func _on_file_selected(path: String) -> void:
	_set_pending(true)
	SB.profile_file_requested.emit(path, name_field.text, get_instance_id())


func _on_profile_import_finished(request_id: int, message: String) -> void:
	if request_id == get_instance_id() and _pending and _profile == null:
		_show_result(message)


func _on_profile_update_finished(profile_id: String, message: String) -> void:
	if _pending and _profile != null and _profile.id == profile_id:
		_show_result(message)

# --- Public ---

func set_data(data: Dictionary) -> void:
	_profile = data.get("profile") as ProfileInfo
	if _profile == null:
		return
	panel.caption = "ИЗМЕНИТЬ ПРОФИЛЬ"
	description.show()
	name_field.text = _profile.name
	name_field.placeholder_text = "По умолчанию — адрес сервера"
	clipboard_button.hide()
	file_button.hide()
	manual_button.text = "Заменить конфигурацию"
	content.placeholder_text = "Вставьте новую JSON-конфигурацию"
	import_button.text = "Сохранить"
	import_button.show()

# --- Private ---

func _show_result(message: String) -> void:
	_set_pending(false)
	if message.is_empty():
		content.clear()
		close_dialog({"imported": true} if _profile == null else {"updated": true})
	else:
		error_label.text = message

func _set_pending(pending: bool) -> void:
	_pending = pending
	error_label.text = ""
	import_button.disabled = pending
	clipboard_button.disabled = pending
	file_button.disabled = pending
	manual_button.disabled = pending
	if _profile != null:
		cancel_button.disabled = pending
		name_field.editable = not pending
		content.editable = not pending
