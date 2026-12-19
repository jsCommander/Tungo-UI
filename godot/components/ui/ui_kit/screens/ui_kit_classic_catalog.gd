extends PanelContainer

# --- @onready ---

@onready var period: KitSelectField = %Period
@onready var source: KitSelectField = %Source
@onready var size_selectors: Array[KitSelect] = [%SmallSelect, %MediumSelect, %LargeSelect]

# --- Lifecycle ---

func _ready() -> void:
	for label: String in ["Этот запуск", "Сегодня", "Последние 7 дней", "Весь журнал"]:
		period.select.add_item(label)
	for label: String in ["Все источники", "UI", "CORE", "SERVICE", "IPC"]:
		source.select.add_item(label)
		for selector: KitSelect in size_selectors:
			selector.add_item(label)
