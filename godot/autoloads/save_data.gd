extends Node

# --- Constants ---

const LIGHT: Theme = preload("res://resources/themes/light.tres")
const DARK: Theme = preload("res://resources/themes/dark.tres")

# --- Signals ---

signal appearance_changed
signal settings_changed

# --- State ---

var theme_mode: Constants.ThemeMode = Constants.ThemeMode.SYSTEM
var selected_profile_id: String = ""
var ui_scale: float = 1.0
var mascot_sound: bool = false
var enabled: bool = false
var _path: String = "user://preferences.cfg"

# --- Lifecycle ---

func _ready() -> void:
	enabled = not OS.get_cmdline_user_args().has("--test-profile")
	if enabled:
		var config: ConfigFile = ConfigFile.new()
		var result: Error = config.load(_path)
		if result == OK:
			var value: String = str(config.get_value("ui", "theme_mode", "system"))
			var index: int = Constants.THEME_MODES.find(value)
			theme_mode = index as Constants.ThemeMode if index >= 0 else Constants.ThemeMode.SYSTEM
			selected_profile_id = str(config.get_value("ui", "selected_profile_id", ""))
			var saved_scale: float = float(config.get_value("ui", "scale", 1.0))
			ui_scale = saved_scale if saved_scale in Constants.UI_SCALES else 1.0
			mascot_sound = bool(config.get_value("ui", "mascot_sound", false))
		elif result != ERR_FILE_NOT_FOUND:
			SB.operation_finished.emit("Не удалось прочитать настройки интерфейса. Используются стандартные.")
	if DisplayServer.is_dark_mode_supported():
		DisplayServer.set_system_theme_change_callback(_on_system_theme_changed)

# --- Handlers ---

func _on_system_theme_changed() -> void:
	if theme_mode == Constants.ThemeMode.SYSTEM:
		appearance_changed.emit()

# --- Public ---

func current_theme() -> Theme:
	var dark: bool = theme_mode == Constants.ThemeMode.DARK
	if theme_mode == Constants.ThemeMode.SYSTEM:
		dark = DisplayServer.is_dark_mode_supported() and DisplayServer.is_dark_mode()
	return DARK if dark else LIGHT


func set_theme_mode(mode: Constants.ThemeMode) -> void:
	theme_mode = mode
	_save()
	appearance_changed.emit()


func select_profile(profile_id: String) -> void:
	selected_profile_id = profile_id
	_save()


func set_ui_scale(value: float) -> void:
	assert(value in Constants.UI_SCALES, "Unsupported UI scale: %s" % value)
	ui_scale = value
	_save()
	appearance_changed.emit()


func set_mascot_sound(value: bool) -> void:
	mascot_sound = value
	_save()


func application_settings(revision: int) -> ApplicationSettings:
	var result: ApplicationSettings = ApplicationSettings.new()
	result.revision = revision
	result.theme_mode = Constants.THEME_MODES[theme_mode]
	result.selected_profile_id = selected_profile_id
	result.ui_scale = ui_scale
	result.mascot_sound = mascot_sound
	return result


func apply_backend_settings(settings: ApplicationSettings) -> void:
	var index: int = Constants.THEME_MODES.find(settings.theme_mode)
	var changed: bool = index != int(theme_mode) or ui_scale != settings.ui_scale or mascot_sound != settings.mascot_sound
	theme_mode = index as Constants.ThemeMode
	selected_profile_id = settings.selected_profile_id
	ui_scale = settings.ui_scale
	mascot_sound = settings.mascot_sound
	_save(false)
	if changed:
		appearance_changed.emit()

# --- Private ---

func _save(notify: bool = true) -> void:
	if not enabled:
		return
	var config: ConfigFile = ConfigFile.new()
	config.set_value("ui", "theme_mode", Constants.THEME_MODES[theme_mode])
	config.set_value("ui", "selected_profile_id", selected_profile_id)
	config.set_value("ui", "scale", ui_scale)
	config.set_value("ui", "mascot_sound", mascot_sound)
	if config.save(_path) != OK:
		SB.operation_finished.emit("Не удалось сохранить настройки интерфейса.")
	if notify:
		settings_changed.emit()
