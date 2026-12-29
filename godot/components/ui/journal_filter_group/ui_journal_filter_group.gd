class_name JournalFilterGroup extends VBoxContainer

# --- Constants ---

const LEVELS: PackedStringArray = ["DEBUG", "INFO", "WARN", "ERROR"]
const RECENT_COUNTS: PackedInt32Array = [100, 500, 1000, 5000]
const OPTION_HINTS: Dictionary[String, String] = {
	"UI": "Действия в приложении, например открытие настроек.",
	"CORE": "Передача данных между устройством и VPN-сервером.",
	"SERVICE": "Подключение, отключение и восстановление VPN.",
	"DEBUG": "Технические подробности для поиска причин сбоя.",
	"INFO": "Обычные события, например успешное подключение.",
	"WARN": "Возможная проблема. VPN может продолжать работать.",
	"ERROR": "Что-то не получилось, например подключиться к серверу.",
}

# --- @onready ---

@onready var source_field: KitMultiSelectField = %Source
@onready var level_field: KitMultiSelectField = %Level
@onready var recent_field: KitSelectField = %Recent
@onready var period_field: KitSelectField = %Period
@onready var source: MenuButton = source_field.menu
@onready var level: MenuButton = level_field.menu
@onready var recent_count: KitSelect = recent_field.select

# --- Lifecycle ---

func _ready() -> void:
	var defaults: JournalQuery = JournalQuery.new()
	source_field.configure("Источники", defaults.sources, defaults.sources, false, OPTION_HINTS)
	level_field.configure("Уровни", LEVELS, defaults.levels, false, OPTION_HINTS)
	for id: Constants.JournalExportPeriod in Constants.JOURNAL_EXPORT_LABELS:
		period_field.select.add_item(Constants.JOURNAL_EXPORT_LABELS[id], id)
	for count: int in RECENT_COUNTS:
		recent_count.add_item(str(count), count)

# --- Public ---

func filters() -> JournalQuery:
	var query: JournalQuery = JournalQuery.new()
	query.sources = source_field.selection()
	query.levels = level_field.selection()
	query.limit = recent_count.get_selected_id()
	query.period = period_field.select.get_selected_id() as Constants.JournalExportPeriod
	return query


func present(query: JournalQuery) -> void:
	source_field.present(query.sources)
	level_field.present(query.levels)
	recent_count.select(recent_count.get_item_index(query.limit))
	period_field.select.select(period_field.select.get_item_index(query.period))
