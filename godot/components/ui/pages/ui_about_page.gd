class_name AboutPage extends KitSection

# --- @onready ---

@onready var about_version: Label = %AboutVersion

# --- Lifecycle ---

func _ready() -> void:
	super._ready()
	SD.language_changed.connect(_on_language_changed)
	_on_language_changed()

# --- Handlers ---

func _on_language_changed() -> void:
	about_version.text = tr("Версия %s") % Constants.VERSION
