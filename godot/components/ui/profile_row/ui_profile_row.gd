class_name ProfileRow extends PanelContainer

# --- Signals ---

signal edit_requested(profile: ProfileInfo)
signal delete_requested(profile: ProfileInfo)

# --- @onready ---

@onready var title_label: Label = %ProfileTitle
@onready var transport_badge: TextureRect = %Transport
@onready var endpoint_label: Label = %Endpoint
@onready var invalid_badge: Label = %Invalid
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

func configure(profile: ProfileInfo, locked: bool) -> void:
	_profile = profile
	title_label.text = profile.name
	transport_badge.texture = VpnPresentation.TRANSPORT_BADGES.get(profile.transport)
	transport_badge.visible = transport_badge.texture != null
	transport_badge.accessibility_name = VpnPresentation.transport_name(profile.transport)
	endpoint_label.text = profile.endpoint
	invalid_badge.visible = profile.invalid
	edit_button.disabled = locked
	delete_button.disabled = locked
