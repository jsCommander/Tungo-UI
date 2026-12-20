extends PanelContainer

# --- @onready ---

@onready var period_field: KitSelectField = %Period
@onready var source: KitSelectField = %Source
@onready var size_selectors: Array[KitSelect] = [%SmallSelect, %MediumSelect, %LargeSelect]

# --- Lifecycle ---

func _ready() -> void:
	var period: KitSelect = period_field.select
	for id: Constants.JournalExportPeriod in Constants.JOURNAL_EXPORT_LABELS:
		period.add_item(Constants.JOURNAL_EXPORT_LABELS[id], id)
	period.select(period.get_item_index(Constants.JournalExportPeriod.RUN))
	for label: String in ["Все источники", "UI", "CORE", "SERVICE", "IPC"]:
		source.select.add_item(label)
		for selector: KitSelect in size_selectors:
			selector.add_item(label)
