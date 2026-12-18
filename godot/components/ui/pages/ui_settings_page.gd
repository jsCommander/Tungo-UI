class_name SettingsPage extends MarginContainer

# --- Signals ---

signal page_requested(page: Constants.Page)

# --- @onready ---

@onready var settings_sections: VBoxContainer = %SettingsSections
@onready var section_profiles: Button = %SectionProfiles
@onready var section_logs: Button = %SectionLogs
@onready var section_appearance: Button = %SectionAppearance
@onready var section_routing: Button = %SectionRouting
@onready var section_sound: Button = %SectionSound
@onready var section_update: Button = %SectionUpdate
@onready var section_about: Button = %SectionAbout

# --- Lifecycle ---

func _ready() -> void:
	section_profiles.pressed.connect(page_requested.emit.bind(Constants.Page.PROFILES))
	section_logs.pressed.connect(page_requested.emit.bind(Constants.Page.LOGS))
	section_appearance.pressed.connect(page_requested.emit.bind(Constants.Page.APPEARANCE))
	section_routing.pressed.connect(page_requested.emit.bind(Constants.Page.ROUTING))
	section_sound.pressed.connect(page_requested.emit.bind(Constants.Page.SOUND))
	section_update.pressed.connect(page_requested.emit.bind(Constants.Page.UPDATE))
	section_about.pressed.connect(page_requested.emit.bind(Constants.Page.ABOUT))

# --- Public ---

func apply_density(density: Constants.UiDensity) -> void:
	var compact: bool = density == Constants.UiDensity.COMPACT
	section_profiles.visible = compact
	section_logs.visible = compact
