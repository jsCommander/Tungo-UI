extends BaseDialog

# --- @onready ---

@onready var period_field: KitSelectField = %Period
@onready var download: Button = %Download
@onready var copy: Button = %Copy
@onready var close: Button = %Close

# --- Lifecycle ---

func _ready() -> void:
	var period: OptionButton = period_field.select
	period.add_item("Этот запуск", Constants.JournalExportPeriod.RUN)
	period.add_item("Сегодня", Constants.JournalExportPeriod.TODAY)
	period.add_item("Последние 7 дней", Constants.JournalExportPeriod.WEEK)
	period.add_item("Весь журнал", Constants.JournalExportPeriod.ALL)
	download.pressed.connect(_on_export.bind(false))
	copy.pressed.connect(_on_export.bind(true))
	close.pressed.connect(_on_close)
	copy.disabled = not DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD)

# --- Handlers ---

func _on_export(to_clipboard: bool) -> void:
	close_dialog({"period": period_field.select.get_selected_id(), "clipboard": to_clipboard})


func _on_close() -> void:
	close_dialog({})
