class_name BottomNavigation extends MarginContainer

# --- Signals ---

signal page_requested(page: Constants.Page)

# --- @onready ---

@onready var home_button: Button = %Home
@onready var settings_button: Button = %Settings
@onready var home_caption: Label = %HomeCaption
@onready var settings_caption: Label = %SettingsCaption

# --- State ---

var _page: Constants.Page = Constants.Page.HOME

# --- Lifecycle ---

func _ready() -> void:
	home_button.pressed.connect(_on_page_pressed.bind(Constants.Page.HOME))
	settings_button.pressed.connect(_on_page_pressed.bind(Constants.Page.SETTINGS))
	theme_changed.connect(_on_theme_changed)
	present(_page)

# --- Handlers ---

func _on_page_pressed(page: Constants.Page) -> void:
	page_requested.emit(page)


func _on_theme_changed() -> void:
	present(_page)

# --- Public ---

func present(page: Constants.Page) -> void:
	_page = page
	var home: bool = page == Constants.Page.HOME
	home_button.set_pressed_no_signal(home)
	settings_button.set_pressed_no_signal(not home)
	var active: Color = get_theme_color("font_pressed_color", "NavButton")
	var inactive: Color = get_theme_color("font_color", "Label")
	home_caption.add_theme_color_override("font_color", active if home else inactive)
	settings_caption.add_theme_color_override("font_color", inactive if home else active)
