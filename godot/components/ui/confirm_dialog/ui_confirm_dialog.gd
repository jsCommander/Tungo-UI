extends BaseDialog

# --- @onready ---

@onready var confirm: Button = %Confirm
@onready var cancel: Button = %Cancel

# --- Lifecycle ---

func _ready() -> void:
	confirm.pressed.connect(_on_confirm)
	cancel.pressed.connect(_on_cancel)

# --- Handlers ---

func _on_confirm() -> void:
	close_dialog({"confirmed": true})


func _on_cancel() -> void:
	close_dialog({})
