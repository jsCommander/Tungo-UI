extends BaseDialog

# --- @onready ---

@onready var filters: JournalFilterGroup = %Filters
@onready var cancel: Button = %Cancel
@onready var apply: Button = %Apply

# --- Lifecycle ---

func _ready() -> void:
	filters.recent_count.popup_bottom_limit = apply
	filters.period_field.select.popup_bottom_limit = apply
	cancel.pressed.connect(_on_cancel)
	apply.pressed.connect(_on_apply)

# --- Handlers ---

func _on_cancel() -> void:
	close_dialog({})


func _on_apply() -> void:
	close_dialog({"filters": filters.filters()})

# --- Public ---

func set_data(data: Dictionary) -> void:
	filters.present(data["filters"] as JournalQuery)
