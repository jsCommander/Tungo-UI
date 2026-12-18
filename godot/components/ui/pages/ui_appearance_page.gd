class_name AppearancePage extends MarginContainer

# --- @onready ---

@onready var scale_field: KitSelectField = %ScaleField
@onready var theme_field: KitSelectField = %ThemeField
@onready var language_field: KitSelectField = %LanguageField
@onready var scale_picker: OptionButton = scale_field.select
@onready var theme_picker: OptionButton = theme_field.select
@onready var language_picker: OptionButton = language_field.select

# --- Lifecycle ---

func _ready() -> void:
	for scale: float in Constants.UI_SCALES:
		scale_picker.add_item("%d %%" % roundi(scale * 100))
	scale_picker.item_selected.connect(_on_scale_selected)
	theme_picker.add_item("Системная", Constants.ThemeMode.SYSTEM)
	theme_picker.add_item("Светлая", Constants.ThemeMode.LIGHT)
	theme_picker.add_item("Тёмная", Constants.ThemeMode.DARK)
	theme_picker.item_selected.connect(_on_theme_selected)
	language_picker.add_item("Русский")
	language_picker.add_item("English")
	language_picker.item_selected.connect(_on_language_selected)
	SD.appearance_changed.connect(_on_appearance_changed)
	SD.language_changed.connect(_on_language_changed)
	_on_appearance_changed()
	_on_language_changed()

# --- Handlers ---

func _on_scale_selected(index: int) -> void:
	SD.set_ui_scale(Constants.UI_SCALES[index])


func _on_theme_selected(index: int) -> void:
	SD.set_theme_mode(theme_picker.get_item_id(index) as Constants.ThemeMode)


func _on_language_selected(index: int) -> void:
	SD.set_language(SD.LANGUAGES[index])


func _on_appearance_changed() -> void:
	scale_picker.select(Constants.UI_SCALES.find(SD.ui_scale))
	theme_picker.select(theme_picker.get_item_index(SD.theme_mode))


func _on_language_changed() -> void:
	language_picker.select(SD.LANGUAGES.find(SD.language))
