extends BaseDialog

# --- @onready ---

@onready var confirm: Button = %Confirm
@onready var cancel: Button = %Cancel
@onready var panel: DialogPanel = %Panel
@onready var title: Label = %Title
@onready var note: Label = %Note
@onready var actions: HBoxContainer = %Actions

# --- Lifecycle ---

func _ready() -> void:
	confirm.pressed.connect(_on_confirm)
	cancel.pressed.connect(_on_cancel)

# --- Handlers ---

func _on_confirm() -> void:
	close_dialog({"confirmed": true})


func _on_cancel() -> void:
	close_dialog({})


# --- Public ---

func set_data(data: Dictionary) -> void:
	panel.caption = data.get("caption", panel.caption)
	title.text = data.get("title", title.text)
	title.visible = not title.text.is_empty()
	note.text = data.get("note", note.text)
	cancel.text = data.get("cancel", cancel.text)
	cancel.visible = not cancel.text.is_empty()
	actions.alignment = BoxContainer.ALIGNMENT_END if cancel.visible else BoxContainer.ALIGNMENT_CENTER
	confirm.text = data.get("confirm", confirm.text)
	confirm.theme_type_variation = data.get("confirm_style", confirm.theme_type_variation)
