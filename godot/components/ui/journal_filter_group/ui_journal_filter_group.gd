class_name JournalFilterGroup extends GridContainer

# --- Constants ---

const LEVELS: PackedStringArray = ["DEBUG", "INFO", "WARN", "ERROR"]
const RECENT_COUNTS: PackedInt32Array = [100, 500, 1000, 5000]
const DEFAULT_RECENT_COUNT: int = 500

# --- Signals ---

signal changed

# --- Exports ---

@export var toolbar_layout: bool = false

# --- @onready ---

@onready var source_field: KitSelectField = %Source
@onready var level_field: KitSelectField = %Level
@onready var recent_field: KitSelectField = %Recent
@onready var source: OptionButton = source_field.select
@onready var level: OptionButton = level_field.select
@onready var recent_count: OptionButton = recent_field.select

# --- Lifecycle ---

func _ready() -> void:
	if toolbar_layout:
		for field: KitSelectField in [source_field, level_field, recent_field]:
			field.show_caption = false
			field.select.fit_to_longest_item = true
	source.add_item("Все источники" if toolbar_layout else "Все")
	for value: String in Constants.JOURNAL_SOURCES:
		source.add_item(value)
	level.add_item("Все уровни" if toolbar_layout else "Все")
	for value: String in LEVELS:
		level.add_item(value)
	for count: int in RECENT_COUNTS:
		recent_count.add_item("Последние %d" % count if toolbar_layout else str(count), count)
	recent_count.select(recent_count.get_item_index(DEFAULT_RECENT_COUNT))
	for select: OptionButton in [source, level, recent_count]:
		select.item_selected.connect(changed.emit.unbind(1))

# --- Public ---

func filters() -> JournalQuery:
	var query: JournalQuery = JournalQuery.new()
	query.source = Constants.JOURNAL_SOURCES[source.selected - 1] if source.selected > 0 else ""
	query.level = LEVELS[level.selected - 1] if level.selected > 0 else ""
	query.limit = recent_count.get_selected_id()
	return query


func present(query: JournalQuery) -> void:
	source.select(Constants.JOURNAL_SOURCES.find(query.source) + 1)
	level.select(LEVELS.find(query.level) + 1)
	recent_count.select(recent_count.get_item_index(query.limit))
