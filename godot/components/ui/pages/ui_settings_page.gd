class_name SettingsPage extends MarginContainer

# --- Constants ---

const CONFIRM_DIALOG: PackedScene = preload("res://components/ui/confirm_dialog/ui_confirm_dialog.tscn")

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
@onready var section_quit: Button = %SectionQuit
@onready var section_reports: Button = %SectionReports

# --- State ---

var dialog_manager: DialogManager

# --- Lifecycle ---

func _ready() -> void:
	section_profiles.pressed.connect(page_requested.emit.bind(Constants.Page.PROFILES))
	section_logs.pressed.connect(page_requested.emit.bind(Constants.Page.LOGS))
	section_appearance.pressed.connect(page_requested.emit.bind(Constants.Page.APPEARANCE))
	section_routing.pressed.connect(page_requested.emit.bind(Constants.Page.ROUTING))
	section_sound.pressed.connect(page_requested.emit.bind(Constants.Page.SOUND))
	section_update.pressed.connect(page_requested.emit.bind(Constants.Page.UPDATE))
	section_about.pressed.connect(page_requested.emit.bind(Constants.Page.ABOUT))
	section_quit.visible = OS.has_feature("pc")
	section_quit.pressed.connect(_on_quit_pressed)
	section_reports.pressed.connect(page_requested.emit.bind(Constants.Page.ERROR_REPORTS))

# --- Handlers ---

func _on_quit_pressed() -> void:
	var result: Dictionary = await dialog_manager.open_dialog(CONFIRM_DIALOG, {
		"caption": "Выход",
		"title": "Выйти из TunGo?",
		"note": "При выходе VPN отключится.",
		"confirm": "Выход",
		"cancel": "Отмена",
	})
	if result.get("confirmed", false):
		SB.app_quit_requested.emit()

# --- Public ---

func apply_density(density: Constants.UiDensity) -> void:
	var compact: bool = density == Constants.UiDensity.COMPACT
	section_profiles.visible = compact
	section_logs.visible = compact
