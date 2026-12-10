extends Node

# --- Constants ---

const UI_EVENT_CODES: Dictionary[String, String] = {
	"APP\nИнтерфейс открыт": "app_opened",
	"APP\nВозврат в приложение. Запрошена сверка состояния со службой": "app_resumed",
	"CONNECTION\nПользователь запросил подключение": "connect_requested",
	"CONNECTION\nПользователь запросил отключение": "disconnect_requested",
	"PROFILES\nЗапрошен импорт профиля из файла": "profile_file_requested",
	"PROFILES\nЗапрошен импорт профиля из текста": "profile_text_requested",
	"PROFILES\nПользователь подтвердил удаление профиля": "profile_delete_requested",
	"PROFILES\nОткрыта форма импорта": "profile_import_opened",
	"APPEARANCE\nВыбрана тема: Системная": "theme_system",
	"APPEARANCE\nВыбрана тема: Светлая": "theme_light",
	"APPEARANCE\nВыбрана тема: Тёмная": "theme_dark",
}
const PAGE_EVENT_CODES: Array[String] = ["page_home", "page_profiles", "page_settings", "page_logs", "page_about", "page_appearance", "page_routing"]

# --- Signals ---

signal stopped

# --- State ---

var view: VpnView = VpnView.new()
var local_logs: Array[JournalEntry] = []
var _backend: VpnControlClient
var _stopping: bool = false
var _cache: VpnViewCache
var _clear_request: int = -1
var apps: Array[RoutingApp] = []
var apps_message: String = ""
var apps_loading: bool = false
var apps_received: bool = false
var _event_prefix: String = "%d-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec(), randi()]
var _event_sequence: int = 0
var _events_inflight: bool = false
var _events_failed: bool = false
var _clearing_logs: bool = false
var _settings_revision: int = -1
var _settings_saving: bool = false
var _settings_dirty: bool = false
var _settings_failed: bool = false

# --- Lifecycle ---

func _ready() -> void:
	SB.connection_requested.connect(_on_connection_requested)
	SB.disconnection_requested.connect(_on_disconnection_requested)
	SB.profile_file_requested.connect(_on_profile_file_requested)
	SB.profile_import_requested.connect(_on_profile_import_requested)
	SB.profile_delete_requested.connect(_on_profile_delete_requested)
	SB.ui_event.connect(_on_ui_event)
	SB.routing_requested.connect(_on_routing_requested)
	SB.app_catalog_requested.connect(_on_app_catalog_requested)
	SD.settings_changed.connect(_on_preferences_changed)
	if OS.get_cmdline_user_args().has("--test-profile"):
		var fixture_executable: String = ""
		var fixture_directory: String = ""
		for argument: String in OS.get_cmdline_user_args():
			if argument.begins_with("--fixture-backend="):
				fixture_executable = argument.trim_prefix("--fixture-backend=")
			elif argument.begins_with("--fixture-directory="):
				fixture_directory = argument.trim_prefix("--fixture-directory=")
		if not fixture_executable.is_empty() and fixture_directory.is_absolute_path():
			start_backend(fixture_executable, fixture_directory)
		return
	var executable: String = OS.get_executable_path().get_base_dir().path_join("tungo-backend.exe" if OS.has_feature("windows") else "tungo-backend")
	if OS.has_feature("editor"):
		executable = ProjectSettings.globalize_path("res://temp/bin/tungo-backend")
		if OS.has_feature("linux") and not OS.has_feature("android"):
			executable = ProjectSettings.globalize_path("res://temp/bin/linux/tungo-backend")
		elif OS.has_feature("windows"):
			executable = ProjectSettings.globalize_path("res://temp/bin/windows/tungo-backend.exe")
	start_backend(executable)


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_RESUMED and _backend != null:
		_on_ui_event("APP", "Возврат в приложение. Запрошена сверка состояния со службой")
		_backend.refresh()
		if apps_received:
			_on_app_catalog_requested()

# --- Handlers ---

func _on_connection_requested(profile_id: String) -> void:
	_on_ui_event("CONNECTION", "Пользователь запросил подключение")
	if _available():
		_backend.connect_profile(profile_id)


func _on_disconnection_requested() -> void:
	_on_ui_event("CONNECTION", "Пользователь запросил отключение")
	if _available():
		_backend.disconnect_profile()


func _on_profile_file_requested(path: String, profile_name: String) -> void:
	_on_ui_event("PROFILES", "Запрошен импорт профиля из файла")
	if _available():
		_backend.import_file(path, profile_name)


func _on_profile_import_requested(content: String, profile_name: String) -> void:
	_on_ui_event("PROFILES", "Запрошен импорт профиля из текста")
	if _available():
		_backend.import_profile(content, profile_name)


func _on_profile_delete_requested(profile_id: String) -> void:
	_on_ui_event("PROFILES", "Пользователь подтвердил удаление профиля")
	if _available():
		_backend.delete_profile(profile_id)


func _on_routing_requested(settings: AppRoutingSettings, reset: bool) -> void:
	if _available():
		_backend.save_routing(settings, reset)
	else:
		SB.routing_saved.emit("VPN-служба недоступна.")


func _on_app_catalog_requested() -> void:
	if apps_loading:
		return
	if _available():
		apps_loading = true
		SB.app_catalog_changed.emit()
		_backend.request_apps()


func _on_apps_received(next: Array[RoutingApp], message: String) -> void:
	apps_loading = false
	apps_received = message.is_empty()
	apps_message = message
	if message.is_empty():
		apps = next
	SB.app_catalog_changed.emit()


func _on_view_received(next: VpnView) -> void:
	view = next
	if _settings_revision != next.settings.revision:
		_settings_revision = next.settings.revision
		if next.settings.revision == 0:
			_settings_dirty = true
		elif _settings_dirty and SD.application_settings(next.settings.revision).to_wire() == next.settings.to_wire():
			_settings_dirty = false
		elif not _settings_saving and not _settings_dirty:
			SD.apply_backend_settings(next.settings)
	var selected_exists: bool = false
	for profile: ProfileInfo in view.profiles:
		if profile.id == SD.selected_profile_id:
			selected_exists = true
	if not selected_exists:
		var selected: String = view.profiles[0].id if not view.profiles.is_empty() else ""
		if selected != SD.selected_profile_id:
			SD.select_profile(selected)
	if _cache != null and _cache.write(view) != OK:
		SB.operation_finished.emit("Не удалось сохранить копию состояния интерфейса. Профили остаются в VPN-службе.")
	SB.vpn_changed.emit(view)
	if next.journal_error.is_empty():
		_events_failed = false
	_flush_events()
	_flush_preferences()


func _on_operation_completed(request_id: int, message: String) -> void:
	if request_id == _clear_request:
		_clear_request = -1
		_clearing_logs = false
		if message.is_empty():
			local_logs.clear()
			SB.local_logs_changed.emit()
	if not message.is_empty():
		_stopping = false
		_on_diagnostic_recorded("WARN", "COMMAND", "Запрос %d: %s" % [request_id, message])
	SB.operation_finished.emit(message)


func _on_closed() -> void:
	if not _stopping:
		_on_link_lost("VPN-служба завершилась. Последний статус сохранён, но больше не подтверждён.")
	stopped.emit()


func _on_link_lost(message: String) -> void:
	_stopping = false
	view.synchronized = false
	view.sync_message = message
	SB.vpn_changed.emit(view)


func _on_synchronizing() -> void:
	view.synchronized = false
	view.sync_message = ""
	SB.vpn_changed.emit(view)


func _on_ui_event(component: String, message: String) -> void:
	var entry: JournalEntry = JournalEntry.local(Constants.JournalSource.UI, "INFO", component, message)
	entry.event_code = UI_EVENT_CODES.get(component + "\n" + message, "")
	if component == "NAVIGATION":
		var index: int = Constants.PAGE_NAMES.find(message.trim_prefix("Открыт раздел: "))
		if index >= 0:
			entry.event_code = PAGE_EVENT_CODES[index]
	_append_local(entry)


func _on_diagnostic_recorded(level: String, component: String, message: String) -> void:
	var entry: JournalEntry = JournalEntry.local(Constants.JournalSource.IPC, level, component, message)
	entry.event_code = "command_failed" if component == "COMMAND" else ("control_ready" if level == "INFO" else "control_unavailable")
	_append_local(entry)


func _on_client_events_saved(ids: Array[String], message: String) -> void:
	_events_inflight = false
	if not message.is_empty():
		_events_failed = true
		for entry: JournalEntry in local_logs:
			if ids.has(entry.client_id):
				entry.submitted = false
		return
	_flush_events()


func _on_preferences_changed() -> void:
	_settings_dirty = true
	_settings_failed = false
	_flush_preferences()


func _on_settings_saved(settings: ApplicationSettings, message: String) -> void:
	_settings_saving = false
	if settings == null:
		_settings_dirty = true
		_settings_failed = not message.is_empty()
		if not message.is_empty():
			SB.operation_finished.emit(message)
		return
	_settings_revision = settings.revision
	if not _settings_dirty:
		SD.apply_backend_settings(settings)
	_flush_preferences()

# --- Public ---

func start_backend(executable: String, fixture_directory: String = "", test_routing: bool = false) -> void:
	assert(_backend == null, "Only one desktop backend may own the session")
	assert(not OS.get_cmdline_user_args().has("--test-profile") or not fixture_directory.is_empty(), "Tests require an isolated backend and UI cache")
	_settings_revision = -1
	_settings_dirty = false
	_settings_saving = false
	_settings_failed = false
	_events_inflight = false
	_events_failed = false
	_cache = VpnViewCache.new("user://last_view.cfg" if fixture_directory.is_empty() else fixture_directory.path_join("ui-view.cfg"))
	var saved: VpnView = _cache.read()
	if saved != null:
		view = saved
		SB.vpn_changed.emit(view)
	_backend = VpnControlClient.new()
	_backend.view_received.connect(_on_view_received)
	_backend.operation_completed.connect(_on_operation_completed)
	_backend.closed.connect(_on_closed)
	_backend.link_lost.connect(_on_link_lost)
	_backend.synchronizing.connect(_on_synchronizing)
	_backend.diagnostic_recorded.connect(_on_diagnostic_recorded)
	_backend.apps_received.connect(_on_apps_received)
	_backend.logs_exported.connect(SB.logs_exported.emit)
	_backend.client_events_saved.connect(_on_client_events_saved)
	_backend.settings_saved.connect(_on_settings_saved)
	_backend.journal_received.connect(SB.journal_received.emit)
	_backend.journal_query_failed.connect(SB.journal_query_failed.emit)
	_backend.journal_export_ready.connect(SB.journal_export_ready.emit)
	_backend.routing_saved.connect(SB.routing_saved.emit)
	add_child(_backend)
	_backend.start(executable, fixture_directory, test_routing)


func shutdown() -> void:
	_stopping = true
	if _backend == null:
		stopped.emit()
	else:
		_backend.shutdown()


func detach_ui() -> void:
	if _backend != null:
		_backend.close_transport()


func clear_logs() -> void:
	if _available():
		_clearing_logs = true
		_clear_request = _backend.clear_logs()


func export_logs(content: String) -> void:
	if _backend == null:
		SB.logs_exported.emit("Компонент сохранения журнала недоступен.", Constants.AlertKind.ERROR)
	else:
		_backend.export_logs(content)


func query_journal(query: JournalQuery) -> void:
	if _backend != null and view.synchronized:
		_backend.query_journal(query)
	else:
		SB.journal_query_failed.emit(query, "")


func export_journal(query: JournalQuery) -> void:
	if _backend != null and view.synchronized:
		_backend.export_journal(query)
	else:
		SB.journal_export_ready.emit("", "Журнал VPN-службы недоступен.")


func display_scale() -> float:
	return _backend.display_scale() if _backend != null else 1.0

# --- Private ---

func _append_local(entry: JournalEntry) -> void:
	_event_sequence += 1
	entry.client_id = "%s-%d" % [_event_prefix, _event_sequence]
	local_logs.append(entry)
	if local_logs.size() > 500:
		local_logs.pop_front()
	SB.local_logs_changed.emit()
	_flush_events()


func _flush_events() -> void:
	if _backend == null or not view.synchronized or _events_inflight or _events_failed or _clearing_logs:
		return
	var events: Array[Dictionary] = []
	for entry: JournalEntry in local_logs:
		if not entry.submitted and not entry.event_code.is_empty():
			events.append({"id": entry.client_id, "code": entry.event_code})
			entry.submitted = true
			if events.size() == 32:
				break
	if not events.is_empty():
		_events_inflight = true
		_backend.record_events(events)


func _flush_preferences() -> void:
	if _backend == null or not view.synchronized or _settings_revision < 0 or _settings_saving or _settings_failed or not _settings_dirty:
		return
	_settings_saving = true
	_settings_dirty = false
	_backend.save_settings(SD.application_settings(_settings_revision))


func _available() -> bool:
	if _backend == null:
		_on_operation_completed(0, "VPN-компонент недоступен.")
		return false
	return true
