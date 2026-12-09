extends Node

# --- Signals ---

signal stopped

# --- State ---

var view: VpnView = VpnView.new()
var local_logs: Array[VpnLogEntry] = []
var _backend: VpnControlClient
var _stopping: bool = false
var _cache: VpnViewCache
var _clear_request: int = -1
var apps: Array[RoutingApp] = []
var apps_message: String = ""
var apps_loading: bool = false
var apps_received: bool = false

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
	var selected_exists: bool = false
	for profile: ProfileInfo in view.profiles:
		if profile.id == SD.selected_profile_id:
			selected_exists = true
	if not selected_exists:
		SD.select_profile(view.profiles[0].id if not view.profiles.is_empty() else "")
	if _cache != null and _cache.write(view) != OK:
		SB.operation_finished.emit("Не удалось сохранить копию состояния интерфейса. Профили остаются в VPN-службе.")
	SB.vpn_changed.emit(view)


func _on_operation_completed(request_id: int, message: String) -> void:
	if request_id == _clear_request:
		_clear_request = -1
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
	Log.log_info("UI/" + component, message)
	_append_local(VpnLogEntry.local(Constants.LogSource.UI, "INFO", component, message))


func _on_diagnostic_recorded(level: String, component: String, message: String) -> void:
	_append_local(VpnLogEntry.local(Constants.LogSource.IPC, level, component, message))

# --- Public ---

func start_backend(executable: String, fixture_directory: String = "", test_routing: bool = false) -> void:
	assert(_backend == null, "Only one desktop backend may own the session")
	assert(not OS.get_cmdline_user_args().has("--test-profile") or not fixture_directory.is_empty(), "Tests require an isolated backend and UI cache")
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
		_clear_request = _backend.clear_logs()


func export_logs(content: String) -> void:
	if _backend == null:
		SB.logs_exported.emit("Компонент сохранения журнала недоступен.", Constants.AlertKind.ERROR)
	else:
		_backend.export_logs(content)


func display_scale() -> float:
	return _backend.display_scale() if _backend != null else 1.0

# --- Private ---

func _append_local(entry: VpnLogEntry) -> void:
	local_logs.append(entry)
	if local_logs.size() > 500:
		local_logs.pop_front()
	SB.local_logs_changed.emit()


func _available() -> bool:
	if _backend == null:
		_on_operation_completed(0, "VPN-компонент недоступен.")
		return false
	return true
