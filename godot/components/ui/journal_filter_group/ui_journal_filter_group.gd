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

@onready var source_field: KitMultiSelectField = %Source
@onready var level_field: KitMultiSelectField = %Level
@onready var recent_field: KitSelectField = %Recent
@onready var source: MenuButton = source_field.menu
@onready var level: MenuButton = level_field.menu
@onready var recent_count: OptionButton = recent_field.select

# --- Lifecycle ---

func _ready() -> void:
	var defaults: JournalQuery = JournalQuery.new()
	source_field.configure("Источники", defaults.sources, defaults.sources, toolbar_layout)
	level_field.configure("Уровни", LEVELS, defaults.levels, toolbar_layout)
	if toolbar_layout:
		recent_field.show_caption = false
		recent_count.fit_to_longest_item = true
	for count: int in RECENT_COUNTS:
		recent_count.add_item("Последние %d" % count if toolbar_layout else str(count), count)
	recent_count.select(recent_count.get_item_index(DEFAULT_RECENT_COUNT))
	source_field.changed.connect(changed.emit)
	level_field.changed.connect(changed.emit)
	recent_count.item_selected.connect(changed.emit.unbind(1))

# --- Public ---

func filters() -> JournalQuery:
	var query: JournalQuery = JournalQuery.new()
	query.sources = source_field.selection()
	query.levels = level_field.selection()
	query.limit = recent_count.get_selected_id()
	return query


func present(query: JournalQuery) -> void:
	source_field.present(query.sources)
	level_field.present(query.levels)
	recent_count.select(recent_count.get_item_index(query.limit))
