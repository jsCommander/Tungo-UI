class_name ProfileRow extends IndustrialPanel

# --- Signals ---

signal selected(profile_id: String)
signal delete_requested(profile_id: String)

# --- @onready ---

@onready var title_label: Label = %ProfileTitle
@onready var endpoint_label: Label = %Endpoint
@onready var select_button: Button = %Select
@onready var actions: MenuButton = %Actions

# --- State ---

var _profile: ProfileInfo

# --- Lifecycle ---

func _ready() -> void:
	super._ready()
	select_button.pressed.connect(_on_selected)
	var menu: PopupMenu = actions.get_popup()
	menu.add_item("Копировать адрес", 0)
	menu.add_item("Удалить профиль…", 1)
	menu.id_pressed.connect(_on_action)

# --- Handlers ---

func _on_selected() -> void:
	selected.emit(_profile.id)


func _on_action(id: int) -> void:
	if id == 0:
		DisplayServer.clipboard_set(_profile.endpoint)
	else:
		delete_requested.emit(_profile.id)

# --- Public ---

func configure(profile: ProfileInfo, is_selected: bool, is_active: bool, locked: bool) -> void:
	_profile = profile
	highlighted = is_selected
	tooltip_text = profile.name
	title_label.text = profile.name + (" · подключён" if is_active else "")
	endpoint_label.text = profile.endpoint
	select_button.text = "Выбран" if is_selected else "Выбрать"
	select_button.disabled = is_selected or locked
