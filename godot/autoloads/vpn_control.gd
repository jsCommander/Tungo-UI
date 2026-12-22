extends Node

# --- Constants ---

const RECOVERY_MS: int = 5000
const JOURNAL_SAVE_DIAGNOSTICS: Dictionary[String, String] = {
	"journal_export_unavailable": "VPN service unavailable for journal export",
	"journal_export_picker_failed": "Could not open or complete the Android document picker",
	"journal_export_no_document": "The Android document picker returned no destination",
	"journal_export_access_denied": "Android denied access to the selected journal document",
	"journal_export_open_output_failed": "Could not open the journal document for writing",
	"journal_export_write_failed": "Could not write or flush the journal document",
	"journal_export_close_failed": "Could not close the journal document after writing",
	"journal_export_open_input_failed": "Could not reopen the journal document to verify the export",
	"journal_export_verify_failed": "Could not verify the saved journal document",
}

# --- State ---

var view: VpnView:
	get:
		return _view
var power_intent: Constants.PowerIntent:
	get:
		return _power_intent
var local_journal_entries: Array[JournalEntry] = []

var _view: VpnView = VpnView.new()
var _api: VpnApiClient
var _host: VpnPlatformHost = VpnPlatformHost.new()
var _connection: Dictionary = {}
var _connected: bool = false
var _started: bool = false
var _stopping: bool = false
var _power_intent: Constants.PowerIntent = Constants.PowerIntent.NONE
var _permission_request: int = 0
var _permission_profile: String = ""
var _macos_initial_setup_checked: bool = false
var _macos_setup_in_flight: bool = false
var _stop_after_sync: String = ""
var _probe_inflight: bool = false
var _force_probe: bool = false
var _probe_at: int = 0
var _socket: WebSocketPeer
var _socket_at: int = 0
var _socket_deadline: int = 0
var _socket_warning: bool = false
var _recovery_deadline: int = 0
var _link_warning: bool = false
var _instance: String = ""
var _revision: int = -1
var _wire_view: Dictionary = {}
var _event_prefix: String = "%d-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec(), randi()]
var _event_sequence: int = 0
var _events_inflight: bool = false
var _events_failed: bool = false
var _clearing_journal: bool = false
var _settings_revision: int = -1
var _settings_saving: bool = false
var _settings_dirty: bool = false
var _settings_failed: bool = false

# --- Lifecycle ---

func _ready() -> void:
	SB.connection_requested.connect(_on_connection_requested)
	SB.disconnection_requested.connect(_on_disconnection_requested)
	SB.availability_check_requested.connect(_on_availability_check_requested)
	SB.profile_file_requested.connect(_on_profile_file_requested)
	SB.profile_import_requested.connect(_on_profile_import_requested)
	SB.profile_delete_requested.connect(_on_profile_delete_requested)
	SB.profile_update_requested.connect(_on_profile_update_requested)
	SB.journal_ui_event.connect(_on_journal_ui_event)
	SB.routing_requested.connect(_on_routing_requested)
	SB.journal_clear_requested.connect(_on_journal_clear_requested)
	SB.journal_save_requested.connect(_on_journal_save_requested)
	SB.journal_requested.connect(_on_journal_requested)
	SB.journal_export_requested.connect(_on_journal_export_requested)
	SB.vpn_shutdown_requested.connect(_on_shutdown_requested)
	SB.vpn_detach_requested.connect(_on_detach_requested)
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
	if what == NOTIFICATION_APPLICATION_RESUMED and _api != null:
		_on_journal_ui_event("app_resumed", "APP", "Interface resumed; VPN state refresh requested")
		_refresh()


func _process(_delta: float) -> void:
	if not _started:
		return
	var now: int = Time.get_ticks_msec()
	if not _stopping and not _probe_inflight and now >= _probe_at and (not _connected or _socket == null):
		_probe()
	if _connected and not _stopping and _socket == null and now >= _socket_at:
		_subscribe()
	_poll_subscription(now)
	if not _connected and _recovery_deadline > 0 and now >= _recovery_deadline:
		_report_link_failure("Приложение не может проверить состояние VPN. Закройте TunGo, откройте его снова и повторите попытку.")


func _exit_tree() -> void:
	_close_transport()

# --- Handlers ---

func _on_connection_requested(profile_id: String) -> void:
	if _power_intent != Constants.PowerIntent.NONE or _view.snapshot.is_active() or _macos_setup_in_flight:
		return
	_on_journal_ui_event("connect_requested", "CONNECTION", "User requested a connection")
	if not _can_request(true):
		return
	_set_power_intent(Constants.PowerIntent.CONNECT)
	if _uses_macos_service_setup():
		await _prepare_macos_service(profile_id)
		return
	_permission_request += 1
	if _host.prepare_connect(_permission_request):
		await _connect_profile(profile_id)
	else:
		_permission_profile = profile_id


func _on_disconnection_requested() -> void:
	if _power_intent == Constants.PowerIntent.DISCONNECT or _view.snapshot.state == Constants.ConnectionState.DISCONNECTING:
		return
	_on_journal_ui_event("disconnect_requested", "CONNECTION", "User requested disconnection")
	if _macos_setup_in_flight and _power_intent == Constants.PowerIntent.CONNECT:
		_set_power_intent(Constants.PowerIntent.NONE)
		return
	var cancelled: bool = _cancel_permission_request() or (_api != null and _api.cancel_queued_connect())
	if cancelled and not _view.snapshot.is_active():
		_set_power_intent(Constants.PowerIntent.NONE)
		return
	if not _can_request(true):
		return
	_set_power_intent(Constants.PowerIntent.DISCONNECT)
	var instance: String = _instance
	var response: VpnApiClient.Response = await _api.disconnect_profile()
	if response.outcome == VpnApiClient.Outcome.NOT_SENT and not instance.is_empty():
		# A lost connect reply blocks queued writes. Confirm the same service
		# before honoring the user's outstanding stop request.
		_stop_after_sync = instance
		_refresh()
		return
	_finish_power_command(response)


func _on_availability_check_requested(request_id: String) -> void:
	if _api == null:
		SB.availability_check_rejected.emit(request_id, "Нет связи с локальной VPN-службой.")
		return
	var response: VpnApiClient.Response = await _api.check_availability(request_id)
	if response.outcome != VpnApiClient.Outcome.OK:
		SB.availability_check_rejected.emit(request_id, response.message)


func _on_profile_file_requested(path: String, profile_name: String) -> void:
	_on_journal_ui_event("profile_file_requested", "PROFILES", "Profile import from file requested")
	if not _can_request():
		return
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > 1024 * 1024:
		_report_operation(VpnPresentation.error_message(Constants.ErrorCode.PROFILE_FILE_READ), Constants.ErrorCode.PROFILE_FILE_READ)
		return
	var response: VpnApiClient.Response = await _api.add_profile(file.get_as_text(), profile_name)
	_complete_operation(response)


func _on_profile_import_requested(content: String, profile_name: String) -> void:
	_on_journal_ui_event("profile_text_requested", "PROFILES", "Profile import from text requested")
	if _can_request():
		var response: VpnApiClient.Response = await _api.add_profile(content, profile_name)
		_complete_operation(response)


func _on_profile_delete_requested(profile_id: String) -> void:
	_on_journal_ui_event("profile_delete_requested", "PROFILES", "User confirmed profile deletion")
	if _can_request():
		var response: VpnApiClient.Response = await _api.delete_profile(profile_id)
		_complete_operation(response)


func _on_profile_update_requested(profile_id: String, profile_name: String, content: String) -> void:
	if not _can_request():
		SB.profile_update_finished.emit(profile_id, "VPN-служба недоступна.")
		return
	var response: VpnApiClient.Response = await _api.update_profile(profile_id, profile_name, content)
	if response.outcome == VpnApiClient.Outcome.CANCELLED:
		SB.profile_update_finished.emit(profile_id, "Запрос отменён.")
		return
	_complete_operation(response)
	SB.profile_update_finished.emit(profile_id, response.message)


func _on_routing_requested(settings: AppRoutingSettings, reset: bool) -> void:
	if not _can_request():
		SB.routing_saved.emit("VPN-служба недоступна.")
		return
	var response: VpnApiClient.Response = await _api.save_routing(settings, reset)
	if response.outcome == VpnApiClient.Outcome.CANCELLED:
		return
	if response.outcome == VpnApiClient.Outcome.OK:
		if _connected:
			_apply_view(response.body)
		SB.routing_saved.emit("")
		_complete_operation(response)
		return
	_complete_operation(response)
	SB.routing_saved.emit(response.message)


func _on_journal_ui_event(code: String, component: String, message: String) -> void:
	_record_diagnostic(code, "INFO", component, message)


func _on_preferences_changed() -> void:
	_settings_dirty = true
	_settings_failed = false
	_flush_preferences()


func _on_shutdown_requested() -> void:
	if _stopping:
		return
	if _api == null:
		SB.vpn_stopped.emit()
		return
	if not _connected:
		_report_operation("Нельзя подтвердить отключение: нет связи со службой управления VPN.")
		_close_transport()
		SB.vpn_shutdown_failed.emit()
		return
	_stopping = true
	var response: VpnApiClient.Response = await _api.shutdown()
	_stopping = false
	if response.outcome == VpnApiClient.Outcome.CANCELLED:
		return
	if response.outcome == VpnApiClient.Outcome.OK:
		_close_transport()
		SB.vpn_stopped.emit()
	else:
		_complete_operation(response)
		_close_transport()
		SB.vpn_shutdown_failed.emit()


func _on_detach_requested() -> void:
	_close_transport()


func _on_journal_clear_requested() -> void:
	if _clearing_journal or not _can_request():
		return
	_clearing_journal = true
	var response: VpnApiClient.Response = await _api.clear_journal()
	_clearing_journal = false
	if response.outcome == VpnApiClient.Outcome.OK:
		local_journal_entries.clear()
		SB.journal_local_entries_changed.emit()
	_complete_operation(response)


func _on_journal_save_requested(content: String, filename: String) -> void:
	if _api == null:
		_on_journal_save_finished("Не удалось открыть сохранение логов.", Constants.AlertKind.ERROR, "journal_export_unavailable", "VPN API client is unavailable")
	else:
		_host.save_journal(content, filename)


func _on_journal_save_finished(message: String, kind: Constants.AlertKind, diagnostic: String, detail: String) -> void:
	record_journal_save_error(diagnostic, detail)
	SB.journal_save_finished.emit(message, kind)


func _on_journal_requested(query: JournalQuery) -> void:
	if _api == null or not _view.synchronized or _stopping:
		SB.journal_query_failed.emit(query, "")
		return
	var response: VpnApiClient.Response = await _api.get_journal(query)
	match response.outcome:
		VpnApiClient.Outcome.OK:
			SB.journal_received.emit(JournalPage.from_wire(response.body, query))
		VpnApiClient.Outcome.CANCELLED:
			return
		_:
			var message: String = "Не удалось получить логи VPN." if response.outcome == VpnApiClient.Outcome.UNKNOWN else response.message
			SB.journal_query_failed.emit(query, message)
			_refresh_on_unknown(response)


func _on_journal_export_requested(period: Constants.JournalExportPeriod) -> void:
	if _api == null or not _view.synchronized or _stopping:
		_record_diagnostic("journal_export_unavailable", "WARN", "JOURNAL", JOURNAL_SAVE_DIAGNOSTICS["journal_export_unavailable"])
		SB.journal_export_ready.emit("", "Логи VPN-службы недоступны.")
		return
	var response: VpnApiClient.Response = await _api.export_journal(period)
	match response.outcome:
		VpnApiClient.Outcome.OK:
			SB.journal_export_ready.emit(response.body, "")
		VpnApiClient.Outcome.CANCELLED:
			SB.journal_export_ready.emit("", "Экспорт логов отменён.")
		_:
			var message: String = response.message
			if response.outcome == VpnApiClient.Outcome.REJECTED:
				_record_diagnostic("journal_export_rejected", "WARN", "JOURNAL", "The VPN service rejected the journal export", response.diagnostic)
				message = "%s (%s)" % [message, VpnPresentation.error_identifier(response.error_code)]
			elif response.transport_result == HTTPRequest.RESULT_TIMEOUT:
				_record_diagnostic("journal_export_timeout", "WARN", "JOURNAL", "Timed out waiting for the local VPN service to export the journal", response.diagnostic)
				message = "Служба VPN не успела выгрузить журнал. Попробуйте выбрать более короткий период."
			elif response.outcome == VpnApiClient.Outcome.UNKNOWN:
				_record_diagnostic("journal_export_read_failed", "WARN", "JOURNAL", "Could not read the journal export from the VPN service", response.diagnostic)
				message = "Не удалось получить журнал от локальной службы VPN. Попробуйте выгрузить его ещё раз."
			else:
				_record_diagnostic("journal_export_unavailable", "WARN", "JOURNAL", JOURNAL_SAVE_DIAGNOSTICS["journal_export_unavailable"])
			SB.journal_export_ready.emit("", message)
			_refresh_on_unknown(response)


func _on_permission_result(request_id: int, granted: bool) -> void:
	if request_id != _permission_request or _permission_profile.is_empty():
		return
	var profile_id: String = _permission_profile
	_permission_profile = ""
	if not granted:
		_set_power_intent(Constants.PowerIntent.NONE)
		_report_operation(VpnPresentation.error_message(Constants.ErrorCode.VPN_PERMISSION), Constants.ErrorCode.VPN_PERMISSION, true)
	elif _can_request(true):
		await _connect_profile(profile_id)
	else:
		_set_power_intent(Constants.PowerIntent.NONE)


func _on_macos_service_confirmed(accepted: bool, instance: String, profile_id: String) -> void:
	if not accepted or instance != _instance or not _connected or _stopping \
			or (not profile_id.is_empty() and _power_intent != Constants.PowerIntent.CONNECT):
		_finish_macos_setup(profile_id)
		return
	SB.app_notice_requested.emit(tr("Настройка службы VPN…"), Constants.AlertKind.INFO)
	var response: VpnApiClient.Response = await _api.install_tunnel_service()
	var resume_connection: bool = not profile_id.is_empty() and _power_intent == Constants.PowerIntent.CONNECT
	if instance != _instance or not _connected or _stopping:
		_finish_macos_setup(profile_id)
		return
	if response.outcome == VpnApiClient.Outcome.OK:
		SB.app_notice_requested.emit(tr("Служба VPN готова."), Constants.AlertKind.INFO)
		if resume_connection and not _view.snapshot.is_active():
			_macos_setup_in_flight = false
			await _connect_profile(profile_id)
			return
	_finish_macos_setup(profile_id)
	if response.error_code == Constants.ErrorCode.MACOS_SERVICE_CANCELLED:
		SB.app_notice_requested.emit(tr("Настройка службы VPN отменена."), Constants.AlertKind.INFO)
	elif response.outcome != VpnApiClient.Outcome.OK:
		_complete_operation(response, resume_connection)

# --- Public ---

func release_update_api() -> VpnApiClient:
	return _api if _connected else null


func start_backend(executable: String, fixture_directory: String = "", test_routing: bool = false) -> void:
	assert(_api == null, "Only one backend may own the session")
	assert(not OS.get_cmdline_user_args().has("--test-profile") or not fixture_directory.is_empty(), "Tests require an isolated backend")
	_api = VpnApiClient.new()
	add_child(_api)
	_host.configure(executable, fixture_directory, test_routing)
	_host.permission_result.connect(_on_permission_result)
	_host.journal_save_finished.connect(_on_journal_save_finished)
	_started = true
	_begin_recovery()
	_probe()


func display_scale() -> float:
	return _host.display_scale()


func record_journal_save_error(code: String, detail: String) -> void:
	if JOURNAL_SAVE_DIAGNOSTICS.has(code):
		_record_diagnostic(code, "WARN", "JOURNAL", JOURNAL_SAVE_DIAGNOSTICS[code], detail)


func report_update_error(error_code: int, record: bool = true, kind: Constants.AlertKind = Constants.AlertKind.ERROR, detail: String = "") -> void:
	if record:
		var event_name: String = VpnPresentation.ERROR_NAMES.get(error_code, "")
		if not event_name.is_empty():
			_record_diagnostic(event_name, "WARN", "UPDATE", VpnPresentation.error_identifier(error_code), detail)
	SB.app_notice_requested.emit(VpnPresentation.error_message(error_code), kind)


func set_fixture_view(next: VpnView) -> void:
	if OS.get_cmdline_user_args().has("--test-profile") and _api == null:
		_view = next
		SB.vpn_state_changed.emit(_view)

# --- Private ---

func _set_power_intent(intent: Constants.PowerIntent) -> void:
	if _power_intent != intent:
		_power_intent = intent
		SB.vpn_power_intent_changed.emit()


func _cancel_permission_request() -> bool:
	if _permission_profile.is_empty():
		return false
	_permission_profile = ""
	_host.cancel_connect_permission(_permission_request)
	return true


func _uses_macos_service_setup() -> bool:
	return OS.has_feature("macos") and not OS.get_cmdline_user_args().has("--test-profile")


func _prepare_macos_service(profile_id: String) -> void:
	if _macos_setup_in_flight or not _connected or _stopping:
		return
	_macos_setup_in_flight = true
	var instance: String = _instance
	var response: VpnApiClient.Response = await _api.tunnel_service_status()
	if instance != _instance or not _connected or _stopping \
			or (not profile_id.is_empty() and _power_intent != Constants.PowerIntent.CONNECT):
		_finish_macos_setup(profile_id)
		return
	if response.outcome != VpnApiClient.Outcome.OK:
		_finish_macos_setup(profile_id)
		if not profile_id.is_empty():
			_complete_operation(response, true)
		return
	var status: String = str(response.body.get("status", "")) if response.body is Dictionary else ""
	match status:
		"needs_setup", "needs_update":
			SB.macos_service_setup_requested.emit(
				status == "needs_update", not profile_id.is_empty(), _on_macos_service_confirmed.bind(instance, profile_id))
		"ready", "not_required":
			_macos_setup_in_flight = false
			if not profile_id.is_empty():
				await _connect_profile(profile_id)
		_:
			_finish_macos_setup(profile_id)
			if not profile_id.is_empty():
				_report_operation(VpnPresentation.error_message(Constants.ErrorCode.MACOS_SERVICE_INSTALL), Constants.ErrorCode.MACOS_SERVICE_INSTALL, true)


func _finish_macos_setup(profile_id: String) -> void:
	_macos_setup_in_flight = false
	if not profile_id.is_empty() and _power_intent == Constants.PowerIntent.CONNECT:
		_set_power_intent(Constants.PowerIntent.NONE)


func _connect_profile(profile_id: String) -> void:
	var response: VpnApiClient.Response = await _api.connect_profile(profile_id)
	if _power_intent == Constants.PowerIntent.CONNECT:
		_finish_power_command(response)
	elif response.outcome == VpnApiClient.Outcome.OK and _is_snapshot(response.body):
		_apply_view(response.body)


func _finish_power_command(response: VpnApiClient.Response) -> void:
	if response.outcome == VpnApiClient.Outcome.OK:
		if _is_snapshot(response.body):
			_apply_view(response.body)
		else:
			_refresh()
	_set_power_intent(Constants.PowerIntent.NONE)
	_complete_operation(response, true)


func _stop_on_recovered_service() -> void:
	if _stop_after_sync.is_empty():
		return
	var instance: String = _stop_after_sync
	_stop_after_sync = ""
	if instance != _instance or not _view.snapshot.is_active() or _view.snapshot.state == Constants.ConnectionState.DISCONNECTING:
		_set_power_intent(Constants.PowerIntent.NONE)
		return
	_finish_power_command(await _api.disconnect_profile())


func _record_diagnostic(code: String, level: String, component: String, message: String, detail: String = "") -> void:
	# Keep one line per entry, with space for UTF-8 multibyte characters.
	var line: String = detail.replace("\r", " ").replace("\n", " ").left(1024)
	var text: String = message if line.is_empty() else "%s: %s" % [message, line]
	var entry: JournalEntry = JournalEntry.local(Constants.JournalSource.UI, level, component, text)
	entry.event_code = code
	entry.event_detail = line
	_append_local(entry)


func _append_local(entry: JournalEntry) -> void:
	_event_sequence += 1
	entry.client_id = "%s-%d" % [_event_prefix, _event_sequence]
	local_journal_entries.append(entry)
	if local_journal_entries.size() > 500:
		local_journal_entries.pop_front()
	SB.journal_local_entries_changed.emit()
	_flush_events()


func _flush_events() -> void:
	if not _started or _stopping or not _connected or not _view.synchronized or _events_inflight or _events_failed or _clearing_journal:
		return
	var events: Array[Dictionary] = []
	var ids: Array[String] = []
	for entry: JournalEntry in local_journal_entries:
		if not entry.submitted and not entry.event_code.is_empty():
			var event: Dictionary = {"id": entry.client_id, "code": entry.event_code}
			if not entry.event_detail.is_empty():
				event["detail"] = entry.event_detail
			events.append(event)
			ids.append(entry.client_id)
			entry.submitted = true
			if events.size() == 32:
				break
	if events.is_empty():
		return
	_events_inflight = true
	var response: VpnApiClient.Response = await _api.record_events(events)
	_events_inflight = false
	if response.outcome != VpnApiClient.Outcome.OK:
		_events_failed = true
		for entry: JournalEntry in local_journal_entries:
			if ids.has(entry.client_id):
				entry.submitted = false
		_refresh_on_unknown(response)
		return
	_flush_events()


func _flush_preferences() -> void:
	if not _started or _stopping or not _connected or not _view.synchronized or _settings_revision < 0 or _settings_saving or _settings_failed or not _settings_dirty:
		return
	_settings_saving = true
	_settings_dirty = false
	var response: VpnApiClient.Response = await _api.save_settings(SD.application_settings(_settings_revision))
	_settings_saving = false
	if response.outcome != VpnApiClient.Outcome.OK:
		_settings_dirty = true
		_settings_failed = response.outcome in [VpnApiClient.Outcome.REJECTED, VpnApiClient.Outcome.BUSY]
		if _settings_failed:
			_report_operation(response.message, response.error_code)
		if response.outcome != VpnApiClient.Outcome.BUSY and response.outcome != VpnApiClient.Outcome.CANCELLED:
			_refresh()
		return
	var settings: ApplicationSettings = ApplicationSettings.from_wire(response.body)
	_settings_revision = settings.revision
	if not _settings_dirty:
		SD.apply_backend_settings(settings)
	_flush_preferences()


func _can_request(connection_command: bool = false) -> bool:
	if _api == null:
		_report_operation(VpnPresentation.error_message(Constants.ErrorCode.CONTROL_START_FAILED), Constants.ErrorCode.CONTROL_START_FAILED, connection_command)
		return false
	if not _connected or _stopping:
		_report_operation(VpnPresentation.error_message(Constants.ErrorCode.CONTROL_UNAVAILABLE), Constants.ErrorCode.CONTROL_UNAVAILABLE, connection_command)
		return false
	return true


func _complete_operation(response: VpnApiClient.Response, connection_command: bool = false) -> void:
	if not _started or response.outcome == VpnApiClient.Outcome.CANCELLED:
		return
	var message: String = response.message
	var code: int = response.error_code
	if response.outcome == VpnApiClient.Outcome.UNKNOWN:
		code = Constants.ErrorCode.OUTCOME_UNKNOWN
		message = VpnPresentation.error_message(code)
	elif response.outcome == VpnApiClient.Outcome.NOT_SENT:
		code = Constants.ErrorCode.CONTROL_UNAVAILABLE
	elif response.outcome == VpnApiClient.Outcome.BUSY:
		code = Constants.ErrorCode.COMMAND_BUSY
	_report_operation(message, code, connection_command)
	_refresh_on_unknown(response)


func _report_operation(message: String, code: int = Constants.ErrorCode.NONE, connection_command: bool = false) -> void:
	if not message.is_empty():
		_record_diagnostic("command_failed", "WARN", "COMMAND", "UI command failed or its outcome is unknown")
	SB.operation_finished.emit(message, code if code != Constants.ErrorCode.NONE or message.is_empty() else Constants.ErrorCode.UI_ACTION_FAILED, connection_command)


func _refresh_on_unknown(response: VpnApiClient.Response) -> void:
	if response.outcome == VpnApiClient.Outcome.UNKNOWN:
		_refresh()


func _refresh() -> void:
	if not _started or _stopping:
		return
	if not _connected and not _link_warning:
		# Time spent suspended is not a failed foreground probe.
		_recovery_deadline = Time.get_ticks_msec() + RECOVERY_MS
	_force_probe = true
	if not _probe_inflight:
		_probe()


func _close_transport() -> void:
	_started = false
	_connected = false
	_recovery_deadline = 0
	_stop_after_sync = ""
	_set_power_intent(Constants.PowerIntent.NONE)
	_close_subscription()
	if _api != null:
		_cancel_permission_request()
		_api.close()
		_host.close()


func _probe() -> void:
	_probe_at = Time.get_ticks_msec() + 1000
	var connection: Dictionary = _host.connection()
	if connection.is_empty():
		_unavailable()
		_probe_at = Time.get_ticks_msec() + 100
		if not _host.ensure_started():
			_started = false
			_report_link_failure(VpnPresentation.error_message(Constants.ErrorCode.CONTROL_START_FAILED), Constants.ErrorCode.CONTROL_START_FAILED)
		return
	var new_connection: bool = connection != _connection
	if new_connection:
		_connection = connection
		_api.set_connection(connection)
		_close_subscription()
		_socket_at = 0
	_probe_inflight = true
	var response: VpnApiClient.Response = await _api.get_state()
	_probe_inflight = false
	var force: bool = _force_probe
	_force_probe = false
	if not _started or response.outcome == VpnApiClient.Outcome.CANCELLED:
		return
	if response.outcome != VpnApiClient.Outcome.OK or not _is_snapshot(response.body):
		_unavailable()
		_host.ensure_started()
		return
	var recovered: bool = not _connected
	_connected = true
	_api.set_synchronized(true)
	_recovery_deadline = 0
	_link_warning = false
	if recovered or new_connection:
		_record_diagnostic("control_ready", "INFO", "HTTP", "VPN state received via GET /state")
	_apply_view(response.body, recovered or force)
	_stop_on_recovered_service()


func _subscribe() -> void:
	_socket = _api.open_events()
	_socket_deadline = Time.get_ticks_msec() + RECOVERY_MS
	if _socket == null:
		_subscription_failed()


func _poll_subscription(now: int) -> void:
	if _socket == null:
		return
	_socket.poll()
	if _socket.get_ready_state() == WebSocketPeer.STATE_CLOSED or (_socket_deadline > 0 and now >= _socket_deadline):
		_subscription_failed()
		return
	for _index: int in 64:
		if _socket == null or _socket.get_available_packet_count() == 0:
			return
		var message: Variant = _api.read_event(_socket)
		if not message is Dictionary or (not _is_snapshot(message) and (_socket_deadline > 0 or not message.get("stats") is Dictionary)):
			_subscription_failed()
			return
		var first_message: bool = _socket_deadline > 0
		_socket_deadline = 0
		if first_message:
			_socket_warning = false
			_record_diagnostic("events_connected", "INFO", "WEBSOCKET", "VPN event subscription opened via WebSocket /events")
		if _connected:
			_apply_view(message)


func _subscription_failed() -> void:
	_close_subscription()
	if not _socket_warning:
		_socket_warning = true
		_record_diagnostic("events_unavailable", "WARN", "WEBSOCKET", "WebSocket /events unavailable; polling VPN state via GET /state")


func _close_subscription() -> void:
	if _socket != null:
		_socket.close()
		_socket = null
	_socket_at = Time.get_ticks_msec() + 1000
	_probe_at = 0


func _is_snapshot(body: Dictionary) -> bool:
	return body.get("view") is Dictionary and not str(body.get("instance_id", "")).is_empty() and int(body.get("revision", 0)) > 0


func _apply_view(body: Dictionary, force: bool = false) -> void:
	var instance: String = str(body.get("instance_id", ""))
	var revision: int = int(body.get("revision", 0))
	if instance.is_empty() or revision < 1:
		return
	if instance == _instance and revision <= _revision:
		if force:
			_publish_view()
		return
	if body.get("view") is Dictionary:
		_wire_view = body["view"]
	elif instance == _instance and not _wire_view.is_empty() and body.get("stats") is Dictionary:
		_wire_view["snapshot"]["stats"] = body["stats"]
		_wire_view["journal_revision"] = body["journal_revision"]
	else:
		return
	_instance = instance
	_revision = revision
	_publish_view()


func _publish_view() -> void:
	var next: VpnView = VpnView.from_wire(_wire_view)
	next.instance_id = _instance
	if _settings_revision != next.settings.revision:
		_settings_revision = next.settings.revision
		if next.settings.revision == 0:
			_settings_dirty = true
		elif _settings_dirty and SD.application_settings(next.settings.revision).to_wire() == next.settings.to_wire():
			_settings_dirty = false
		elif not _settings_saving and not _settings_dirty:
			SD.apply_backend_settings(next.settings)
	var selected_exists: bool = false
	for profile: ProfileInfo in next.profiles:
		if profile.id == SD.selected_profile_id:
			selected_exists = true
	if not selected_exists:
		var selected: String = next.profiles[0].id if not next.profiles.is_empty() else ""
		if selected != SD.selected_profile_id:
			SD.select_profile(selected)
	_view = next
	SB.vpn_state_changed.emit(_view)
	if not _macos_initial_setup_checked and not SD.macos_service_offered and _uses_macos_service_setup() \
			and next.synchronized and not next.snapshot.is_active():
		_macos_initial_setup_checked = true
		_prepare_macos_service.call_deferred("")
	if next.journal_error == null:
		_events_failed = false
	_flush_events()
	_flush_preferences()


func _unavailable() -> void:
	_connected = false
	_api.set_synchronized(false)
	_close_subscription()
	_probe_at = Time.get_ticks_msec() + 1000
	if _cancel_permission_request():
		_set_power_intent(Constants.PowerIntent.NONE)
	_begin_recovery()


func _begin_recovery() -> void:
	if _recovery_deadline == 0:
		_recovery_deadline = Time.get_ticks_msec() + RECOVERY_MS
		if not _link_warning:
			_mark_view_unconfirmed("")


func _report_link_failure(message: String, code: int = Constants.ErrorCode.CONTROL_UNAVAILABLE) -> void:
	if _link_warning:
		return
	_link_warning = true
	_record_diagnostic("control_unavailable", "WARN", "HTTP", "Could not read VPN state via GET /state")
	_mark_view_unconfirmed(message, code)


func _mark_view_unconfirmed(message: String, code: int = Constants.ErrorCode.NONE) -> void:
	if not _view.synchronized and _view.sync_message == message and _view.sync_error_code == code:
		return
	_view.synchronized = false
	_view.sync_message = message
	_view.sync_error_code = code
	SB.vpn_state_changed.emit(_view)
