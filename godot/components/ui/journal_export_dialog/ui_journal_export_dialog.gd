extends BaseDialog

# --- @onready ---

@onready var period_field: KitSelectField = %Period
@onready var panel: DialogPanel = %Panel
@onready var note: Label = %Note
@onready var inline_choices: PanelContainer = %InlineChoices
@onready var download: Button = %Download
@onready var copy: Button = %Copy
@onready var close: Button = %Close

# --- Lifecycle ---

func _ready() -> void:
	var period: KitSelect = period_field.select
	for id: Constants.JournalExportPeriod in Constants.JOURNAL_EXPORT_LABELS:
		period.add_item(Constants.JOURNAL_EXPORT_LABELS[id], id)
	period.select(period.get_item_index(Constants.JournalExportPeriod.THREE_DAYS))
	period.popup_top_limit = close
	period.popup_bottom_limit = download
	period.inline_choices_requested.connect(_on_inline_choices_requested)
	period.inline_choices_closed.connect(note.show)
	download.pressed.connect(_on_export.bind(false))
	copy.pressed.connect(_on_export.bind(true))
	close.pressed.connect(_on_close)
	copy.disabled = not DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD)

# --- Handlers ---

func _on_inline_choices_requested() -> void:
	var available_height: float = panel.spare_content_height() + note.get_combined_minimum_size().y
	note.hide()
	period_field.select.show_inline_choices(inline_choices, available_height)


func _on_export(to_clipboard: bool) -> void:
	close_dialog({"period": period_field.select.get_selected_id(), "clipboard": to_clipboard})


func _on_close() -> void:
	close_dialog({})
