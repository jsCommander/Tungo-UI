extends Control

# --- @onready ---

@onready var receiver: MarginContainer = %Receiver
@onready var groups: BoxContainer = %Groups
@onready var navigation: GridContainer = %Navigation
@onready var power: Button = %Power
@onready var action: Button = %Action
@onready var profiles: OptionButton = %Profiles
@onready var result: Label = %Result
@onready var _nav: Array[KitNavButton] = [%HomeNav, %ProfilesNav, %LogsNav, %SettingsNav]

# --- Lifecycle ---

func _ready() -> void:
	for index: int in _nav.size():
		_nav[index].pressed.connect(_on_nav_pressed.bind(index))
	for profile_name: String in ["Домашний сервер", "Резервный сервер", "Рабочий сервер"]:
		profiles.add_item(profile_name)
	profiles.select(0)
	power.toggled.connect(_on_power_toggled)
	action.pressed.connect(_on_action_pressed)
	resized.connect(_on_resized)
	_on_nav_pressed(0)
	_on_resized()


# --- Handlers ---

func _on_resized() -> void:
	receiver.custom_minimum_size.x = minf(size.x - 26.0, 620.0)
	var narrow: bool = size.x < 490.0
	navigation.columns = 2 if narrow else 4
	groups.vertical = narrow


func _on_nav_pressed(active: int) -> void:
	for index: int in _nav.size():
		_nav[index].set_current(index == active)


func _on_power_toggled(active: bool) -> void:
	power.text = "Отключить" if active else "Подключить"
	action.disabled = not active
	result.hide()


func _on_action_pressed() -> void:
	result.text = "Демо: контрольная загрузка завершена."
	result.show()
