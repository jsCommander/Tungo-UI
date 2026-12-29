class_name ProfileRow extends PanelContainer

# --- Signals ---

signal edit_requested(profile: ProfileInfo)
signal delete_requested(profile: ProfileInfo)

# --- @onready ---

@onready var title_label: Label = %ProfileTitle
@onready var transport_badge: TextureRect = %Transport
@onready var endpoint_label: Label = %Endpoint
@onready var status_badge: Label = %Status
@onready var edit_button: Button = %Edit
@onready var delete_button: Button = %Delete

# --- State ---

var _profile: ProfileInfo

# --- Lifecycle ---

func _ready() -> void:
	edit_button.pressed.connect(_on_edit)
	delete_button.pressed.connect(_on_delete)

# --- Handlers ---

func _on_edit() -> void:
	edit_requested.emit(_profile)


func _on_delete() -> void:
	delete_requested.emit(_profile)

# --- Public ---

func configure(profile: ProfileInfo, locked: bool, active: bool = false) -> void:
	_profile = profile
	title_label.text = profile.name
	transport_badge.texture = VpnPresentation.TRANSPORT_BADGES.get(profile.transport)
	transport_badge.visible = transport_badge.texture != null
	transport_badge.accessibility_name = VpnPresentation.transport_name(profile.transport)
	endpoint_label.text = profile.endpoint
	endpoint_label.visible = not profile.endpoint.is_empty()
	status_badge.visible = profile.invalid or active
	status_badge.theme_type_variation = &"KitInvalidBadge" if profile.invalid else &"KitActiveBadge"
	status_badge.text = "Недействителен" if profile.invalid else "Активен"
	status_badge.tooltip_text = "Чтобы подключиться, нажмите на карандаш и вставьте новые настройки VPN." if profile.invalid else "VPN использует этот профиль. Чтобы изменить или удалить его, сначала отключите VPN."
	edit_button.disabled = locked or active
	delete_button.disabled = locked or active
