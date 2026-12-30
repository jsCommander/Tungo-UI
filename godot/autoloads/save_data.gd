extends Node

# --- Constants ---

const LIGHT: Theme = preload("res://resources/themes/light.tres")
const DARK: Theme = preload("res://resources/themes/dark.tres")
const LANGUAGES: Array[String] = ["ru", "en"]

# --- Signals ---

signal appearance_changed
signal sfx_mute_changed(muted: bool)
signal error_telemetry_changed(active: bool)
signal selected_profile_changed
signal settings_changed
signal language_changed

# --- State ---

var _current: ApplicationSettings = ApplicationSettings.new()
var _pending: ApplicationSettings
var _saving: ApplicationSettings
var _bootstrap: ApplicationSettings
var theme_mode: String:
	get:
		return _current.theme_mode
var selected_profile_id: String:
	get:
		return _current.selected_profile_id
var ui_scale: float:
	get:
		return _current.ui_scale
var sfx_muted: bool:
	get:
		return _current.sfx_muted
var error_telemetry_enabled: bool:
	get:
		return _current.error_telemetry_enabled
var language: String = "ru"
var preferences_path: String = ""
var enabled: bool:
	get:
		return not preferences_path.is_empty()

# --- Lifecycle ---

func _ready() -> void:
	if not OS.get_cmdline_user_args().has("--test-profile"):
		preferences_path = "user://preferences.cfg"
		var config: ConfigFile = ConfigFile.new()
		var result: Error = config.load(preferences_path)
		if result == OK:
			var value: String = str(config.get_value("ui", "theme_mode", "system"))
			_current.theme_mode = value if value in Constants.THEME_MODES else "system"
			_current.selected_profile_id = str(config.get_value("ui", "selected_profile_id", ""))
			var saved_scale: float = float(config.get_value("ui", "scale", 1.0))
			_current.ui_scale = saved_scale if saved_scale in Constants.UI_SCALES else 1.0
			_current.sfx_muted = bool(config.get_value("audio", "sfx_muted", false))
			_bootstrap = _current
			var saved_language: String = str(config.get_value("ui", "language", "ru"))
			if saved_language in LANGUAGES:
				language = saved_language
		elif result != ERR_FILE_NOT_FOUND:
			SB.operation_finished.emit("Не удалось прочитать настройки интерфейса. Используются стандартные.", Constants.ErrorCode.UI_SETTINGS_READ, false)
	TranslationServer.set_locale(language)
	if DisplayServer.is_dark_mode_supported():
		DisplayServer.set_system_theme_change_callback(_on_system_theme_changed)

# --- Handlers ---

func _on_system_theme_changed() -> void:
	if theme_mode == "system":
		appearance_changed.emit()

# --- Public ---

func current_theme() -> Theme:
	match theme_mode:
		"light":
			return LIGHT
		"dark":
			return DARK
		_:
			return DARK if DisplayServer.is_dark_mode() else LIGHT


func set_theme_mode(mode: String) -> void:
	var next: ApplicationSettings = _current.copy()
	next.theme_mode = mode
	_edit(next)


func set_language(locale: String) -> void:
	if locale not in LANGUAGES or language == locale:
		return
	language = locale
	TranslationServer.set_locale(language)
	_save_cache()
	language_changed.emit()


func select_profile(profile_id: String) -> void:
	var next: ApplicationSettings = _current.copy()
	next.selected_profile_id = profile_id
	_edit(next)


func use_fallback_profile(profile_id: String) -> void:
	# A missing preference changes the displayed choice without starting a write.
	var next: ApplicationSettings = _current.copy()
	next.selected_profile_id = profile_id
	_show(next)
	if _pending != null:
		_pending = next


func set_ui_scale(value: float) -> void:
	assert(value in Constants.UI_SCALES, "Unsupported UI scale: %s" % value)
	var next: ApplicationSettings = _current.copy()
	next.ui_scale = value
	_edit(next)


func set_sfx_muted(muted: bool) -> void:
	if sfx_muted == muted:
		return
	var next: ApplicationSettings = _current.copy()
	next.sfx_muted = muted
	_edit(next)


func set_error_telemetry(value: bool) -> void:
	if error_telemetry_enabled == value:
		return
	var next: ApplicationSettings = _current.copy()
	next.error_telemetry_enabled = value
	_edit(next)


func accept(settings: ApplicationSettings, initial: bool) -> void:
	if initial:
		_saving = null
		if settings.revision == 0 and _bootstrap != null and _pending == null:
			_pending = _bootstrap.copy()
		_bootstrap = null
		if _pending != null and _pending.revision != settings.revision:
			_pending = null
	if _pending == null and _saving == null and (initial or settings.revision >= _current.revision):
		_show(settings)
		_save_cache()


func take_pending() -> ApplicationSettings:
	if _saving != null or _pending == null:
		return null
	_saving = _pending
	_pending = null
	return _saving


func finish(sent: ApplicationSettings, view: VpnView, response: VpnApiClient.Response) -> bool:
	if sent != _saving:
		return false
	_saving = null
	if response.outcome != VpnApiClient.Outcome.OK:
		_pending = null
		_show(view.settings)
		_save_cache()
		return true
	view.confirm_settings(response.body)
	if _pending == null:
		_show(view.settings)
		_save_cache()
	else:
		# A later writer may already have published a newer version. Keep
		# the draft based on our own save so the server can reject a conflict.
		_pending.revision = int(response.body.revision)
	return true

# --- Private ---

func _edit(next: ApplicationSettings) -> void:
	_show(next)
	if enabled:
		_pending = next
		settings_changed.emit()


func _show(next: ApplicationSettings) -> void:
	var previous: ApplicationSettings = _current
	_current = next
	if previous.theme_mode != theme_mode or previous.ui_scale != ui_scale:
		appearance_changed.emit()
	if previous.sfx_muted != sfx_muted:
		sfx_mute_changed.emit(sfx_muted)
	if previous.error_telemetry_enabled != error_telemetry_enabled:
		error_telemetry_changed.emit(error_telemetry_enabled)
	if previous.selected_profile_id != selected_profile_id:
		selected_profile_changed.emit()


func _save_cache() -> void:
	if not enabled:
		return
	var config: ConfigFile = ConfigFile.new()
	config.set_value("ui", "theme_mode", theme_mode)
	config.set_value("ui", "selected_profile_id", selected_profile_id)
	config.set_value("ui", "scale", ui_scale)
	config.set_value("ui", "language", language)
	config.set_value("audio", "sfx_muted", sfx_muted)
	if config.save(preferences_path) != OK:
		SB.operation_finished.emit("Не удалось сохранить настройки интерфейса.", Constants.ErrorCode.UI_SETTINGS_WRITE, false)
