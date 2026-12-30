extends Node

# --- Constants ---

const BackendConnection = preload("res://components/vpn/backend_connection.gd")
const RECOVERY_MS: int = 5000
const STARTUP_MS: int = 40000

# --- State ---

var view: VpnView:
	get:
		return _view
var power_intent: Constants.PowerIntent:
	get:
		return _power_intent
var journal: ClientJournal = ClientJournal.new()

var _view: VpnView = VpnView.new()
var _api: VpnApiClient
var _host: VpnPlatformHost = VpnPlatformHost.new()
var _started: bool = false
var _stopping: bool = false
var _power_intent: Constants.PowerIntent = Constants.PowerIntent.NONE
var _permission_request: int = 0
var _permission_profile: String = ""
var _connect_inflight: bool = false
var _stop_after_sync: String = ""
var _routing_request: AppRoutingSettings
var _socket: WebSocketPeer
var _socket_at: int = 0
var _socket_deadline: int = 0
var _socket_warning: bool = false
var _recovery_deadline: int = 0
var _events: BackendEvents

# --- Lifecycle ---

func _ready() -> void:
	add_child(journal)
	journal.operation_finished.connect(_complete_operation)
	SB.connection_requested.connect(_on_connection_requested)
	SB.disconnection_requested.connect(_on_disconnection_requested)
	SB.availability_check_requested.connect(_on_availability_check_requested)
	SB.profile_file_requested.connect(_on_profile_file_requested)
	SB.profile_import_requested.connect(_on_profile_import_requested)
	SB.profile_delete_requested.connect(_on_profile_delete_requested)
	SB.profile_update_requested.connect(_on_profile_update_requested)
	SB.routing_requested.connect(_on_routing_requested)
	SB.vpn_shutdown_requested.connect(_on_shutdown_requested)
	SB.vpn_exit_requested.connect(_on_shutdown_requested.bind(true))
	SB.vpn_detach_requested.connect(_on_detach_requested)
	SD.settings_changed.connect(_flush_preferences)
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
		if not _permission_profile.is_empty():
			# Android can return the VPN permission result just after resume.
			return
		_poll_subscription(Time.get_ticks_msec())
		SB.journal_ui_event.emit("app_resumed", "APP", "Interface resumed")


func _process(_delta: float) -> void:
	if not _started:
		return
	var now: int = Time.get_ticks_msec()
	if not _stopping and _socket == null and now >= _socket_at:
		_subscribe()
	_poll_subscription(now)
	if _recovery_deadline > 0 and now >= _recovery_deadline:
		_report_link_failure("Приложение не может проверить состояние VPN. Закройте TunGo, откройте его снова и повторите попытку.")


func _exit_tree() -> void:
	_close_transport()

# --- Handlers ---

func _on_connection_requested(profile_id: String) -> void:
	if _connect_inflight or _power_intent != Constants.PowerIntent.NONE or _view.snapshot.is_active() or not _view.can_connect_profile(profile_id):
		return
	SB.journal_ui_event.emit("connect_requested", "CONNECTION", "User requested a connection")
	if not _can_request(true):
		return
	_set_power_intent(Constants.PowerIntent.CONNECT)
	_permission_request += 1
	if _host.prepare_connect(_permission_request):
		await _connect_profile(profile_id)
	else:
		_permission_profile = profile_id


func _on_disconnection_requested() -> void:
	if _power_intent == Constants.PowerIntent.DISCONNECT or _view.snapshot.state == "disconnecting":
		return
	SB.journal_ui_event.emit("disconnect_requested", "CONNECTION", "User requested disconnection")
	if _cancel_permission_request() and not _view.snapshot.is_active():
		_set_power_intent(Constants.PowerIntent.NONE)
		return
	if not _can_request(true):
		return
	_set_power_intent(Constants.PowerIntent.DISCONNECT)
	if _connect_inflight:
		# Do not let Disconnect reach the service ahead of Connect.
		_stop_after_sync = _view.instance_id
		return
	await _disconnect_profile()


func _on_availability_check_requested(request_id: String) -> void:
	if not can_send():
		SB.availability_check_rejected.emit(request_id, "Нет связи с локальной VPN-службой.")
		return
	var response: VpnApiClient.Response = await _api.request(HTTPClient.METHOD_POST, "/availability/check?request_id=" + request_id.uri_encode())
	if response.outcome != VpnApiClient.Outcome.OK:
		SB.availability_check_rejected.emit(request_id, VpnPresentation.error_message(response.error_code))


func _on_profile_file_requested(path: String, profile_name: String, request_id: int) -> void:
	SB.journal_ui_event.emit("profile_file_requested", "PROFILES", "Profile import from file requested")
	if not _can_request():
		SB.profile_import_finished.emit(request_id, "VPN-служба недоступна.")
		return
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > 1024 * 1024:
		_report_operation(VpnPresentation.error_message(Constants.ErrorCode.PROFILE_FILE_READ), Constants.ErrorCode.PROFILE_FILE_READ)
		SB.profile_import_finished.emit(request_id, VpnPresentation.error_message(Constants.ErrorCode.PROFILE_FILE_READ))
		return
	var response: VpnApiClient.Response = await _api.request(HTTPClient.METHOD_POST, "/profiles", {"name": profile_name, "content": file.get_as_text()})
	_finish_import(request_id, response)


func _on_profile_import_requested(content: String, profile_name: String, request_id: int) -> void:
	SB.journal_ui_event.emit("profile_text_requested", "PROFILES", "Profile import from text requested")
	if _can_request():
		var response: VpnApiClient.Response = await _api.request(HTTPClient.METHOD_POST, "/profiles", {"name": profile_name, "content": content})
		_finish_import(request_id, response)
	else:
		SB.profile_import_finished.emit(request_id, "VPN-служба недоступна.")


func _on_profile_delete_requested(profile_id: String) -> void:
	SB.journal_ui_event.emit("profile_delete_requested", "PROFILES", "User confirmed profile deletion")
	if _can_request():
		var response: VpnApiClient.Response = await _api.request(HTTPClient.METHOD_DELETE, "/profiles/" + profile_id.uri_encode())
		_complete_operation(response)


func _on_profile_update_requested(profile_id: String, profile_name: String, content: String) -> void:
	if not _can_request():
		SB.profile_update_finished.emit(profile_id, "VPN-служба недоступна.")
		return
	var response: VpnApiClient.Response = await _api.request(HTTPClient.METHOD_PATCH, "/profiles/" + profile_id.uri_encode(), {"name": profile_name, "content": content})
	if response.outcome == VpnApiClient.Outcome.CANCELLED:
		SB.profile_update_finished.emit(profile_id, "Запрос отменён.")
		return
	_complete_operation(response)
	SB.profile_update_finished.emit(profile_id, VpnPresentation.error_message(response.error_code))


func _on_routing_requested(settings: AppRoutingSettings, reset: bool) -> void:
	if _routing_request != null or not _can_request():
		return
	_routing_request = settings
	SB.routing_saving_changed.emit(true)
	var response: VpnApiClient.Response = await _api.request(HTTPClient.METHOD_PUT, "/routing", {"routing": settings.to_wire(), "reset_routing": reset})
	_complete_operation(response)
	# Success is confirmed by routing_changed, which may already have arrived.
	if _routing_request == settings and response.outcome != VpnApiClient.Outcome.OK:
		_finish_routing()


func _on_shutdown_requested(explicit_exit: bool = false) -> void:
	if _stopping:
		return
	if _api == null:
		SB.vpn_stopped.emit()
		return
	if not _view.synchronized and (_socket == null or _socket.get_ready_state() != WebSocketPeer.STATE_OPEN):
		_report_operation("Нельзя подтвердить отключение: нет связи со службой управления VPN.")
		_close_transport()
		SB.vpn_shutdown_failed.emit()
		return
	_stopping = true
	var response: VpnApiClient.Response = await _api.request(HTTPClient.METHOD_POST, "/shutdown?exit=true" if explicit_exit else "/shutdown", {}, 45.0)
	_stopping = false
	if response.outcome == VpnApiClient.Outcome.CANCELLED:
		return
	if response.outcome == VpnApiClient.Outcome.OK:
		_close_transport()
		SB.vpn_stopped.emit()
	else:
		_complete_operation(response)
		if explicit_exit:
			_close_transport()
		SB.vpn_shutdown_failed.emit()


func _on_detach_requested() -> void:
	_close_transport()


func _on_permission_result(request_id: int, granted: bool) -> void:
	if request_id != _permission_request or _permission_profile.is_empty():
		return
	var profile_id: String = _permission_profile
	_permission_profile = ""
	if not granted:
		_set_power_intent(Constants.PowerIntent.NONE)
		_report_operation(VpnPresentation.error_message(Constants.ErrorCode.VPN_PERMISSION), Constants.ErrorCode.VPN_PERMISSION, true)
	elif _view.can_connect_profile(profile_id) and _can_request(true):
		await _connect_profile(profile_id)
	else:
		_set_power_intent(Constants.PowerIntent.NONE)


func _on_subscription_error(code: int) -> void:
	_unavailable()
	_report_link_failure(VpnPresentation.error_message(code), code)


func _on_startup(stage: String, code: int) -> void:
	_socket_deadline = 0
	if stage == "failed":
		_recovery_deadline = 0
		_report_link_failure(VpnPresentation.error_message(code), code)
		return
	# An authenticated startup event proves the service is alive, even
	# when a replacement process must migrate before it can serve commands.
	_recovery_deadline = Time.get_ticks_msec() + STARTUP_MS
	_set_stage(stage)


func _on_ready_view(next: VpnView) -> void:
	_socket_deadline = 0
	_recovery_deadline = 0
	_socket_warning = false
	_view = next
	SD.accept(next.settings, true)
	_select_available_profile()
	if _permission_profile.is_empty() and _stop_after_sync.is_empty():
		_set_power_intent(Constants.PowerIntent.NONE)
	SB.vpn_state_changed.emit(next)
	journal.record("events_connected", "INFO", "WEBSOCKET", "VPN event subscription opened via WebSocket /events")
	journal.resume(_view.journal_error == null)
	_flush_preferences()
	_finish_pending_stop()


func _on_connection_changed(snapshot: ConnectionSnapshot, readiness_changed: bool) -> void:
	if _permission_profile.is_empty() and _stop_after_sync.is_empty():
		if _power_intent == Constants.PowerIntent.CONNECT or not snapshot.is_active() or snapshot.state == "disconnecting":
			_set_power_intent(Constants.PowerIntent.NONE)
	if readiness_changed:
		SB.vpn_state_changed.emit(_view)
		if _view.synchronized:
			journal.resume(_view.journal_error == null)
			_flush_preferences()
	else:
		SB.connection_changed.emit(_view)


func _on_settings_changed(settings: ApplicationSettings) -> void:
	SD.accept(settings, false)
	_select_available_profile()


func _on_profiles_changed(_items: Array[ProfileInfo]) -> void:
	_select_available_profile()
	SB.profiles_changed.emit(_view)


func _on_routing_changed(routing: AppRoutingView) -> void:
	SB.routing_changed.emit(_view)
	if _routing_request != null and routing.settings.revision != _routing_request.revision:
		_finish_routing()


func _on_reports_changed() -> void:
	SB.reports_changed.emit(_view)


func _on_journal_changed() -> void:
	SB.journal_changed.emit(_view)
	journal.resume(_view.journal_error == null)

# --- Public ---

func can_send() -> bool:
	return _started and not _stopping and _view.synchronized


func release_update_api() -> VpnApiClient:
	return _api if can_send() else null


func start_backend(executable: String, fixture_directory: String = "") -> void:
	assert(_api == null, "Only one backend may own the session")
	assert(not OS.get_cmdline_user_args().has("--test-profile") or not fixture_directory.is_empty(), "Tests require an isolated backend")
	_api = VpnApiClient.new()
	_api.outcome_unknown.connect(_refresh)
	add_child(_api)
	_host.configure(executable, fixture_directory)
	_host.permission_result.connect(_on_permission_result)
	journal.configure(_api, _host)
	_started = true
	_begin_recovery()
	_subscribe()


func display_scale() -> float:
	return _host.display_scale()


func report_update_error(error_code: int, record: bool = true, kind: Constants.AlertKind = Constants.AlertKind.ERROR, detail: String = "") -> void:
	if record:
		var event_name: String = VpnPresentation.ERROR_NAMES.get(error_code, "")
		if not event_name.is_empty():
			journal.record(event_name, "WARN", "UPDATE", VpnPresentation.error_identifier(error_code), detail)
	SB.app_notice_requested.emit(VpnPresentation.error_message(error_code), kind)

# --- Private ---

func _finish_import(request_id: int, response: VpnApiClient.Response) -> void:
	_complete_operation(response)
	SB.profile_import_finished.emit(request_id, "Запрос отменён." if response.outcome == VpnApiClient.Outcome.CANCELLED else VpnPresentation.error_message(response.error_code))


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


func _connect_profile(profile_id: String) -> void:
	_connect_inflight = true
	var response: VpnApiClient.Response = await _api.request(HTTPClient.METHOD_POST, "/connect", {"profile_id": profile_id})
	_connect_inflight = false
	if not _stop_after_sync.is_empty():
		_finish_pending_stop(response.outcome == VpnApiClient.Outcome.OK)
		return
	if _power_intent == Constants.PowerIntent.CONNECT:
		_finish_power_command(response)


func _disconnect_profile() -> void:
	_finish_power_command(await _api.request(HTTPClient.METHOD_POST, "/disconnect"))


func _finish_routing() -> void:
	if _routing_request != null:
		_routing_request = null
		SB.routing_saving_changed.emit(false)


func _finish_power_command(response: VpnApiClient.Response) -> void:
	if response.outcome != VpnApiClient.Outcome.OK:
		_set_power_intent(Constants.PowerIntent.NONE)
	_complete_operation(response, true)


func _finish_pending_stop(connect_accepted: bool = false) -> void:
	if _connect_inflight or _stop_after_sync.is_empty() or not can_send():
		return
	var instance: String = _stop_after_sync
	_stop_after_sync = ""
	if instance != _view.instance_id or (not connect_accepted and not _view.snapshot.is_active()) or _view.snapshot.state == "disconnecting":
		_set_power_intent(Constants.PowerIntent.NONE)
		return
	await _disconnect_profile()


func _flush_preferences() -> void:
	if not can_send():
		return
	var sent: ApplicationSettings = SD.take_pending()
	if sent == null:
		return
	var response: VpnApiClient.Response = await _api.request(HTTPClient.METHOD_PUT, "/settings", {"settings": sent.to_wire()})
	if response.outcome == VpnApiClient.Outcome.OK and not ApplicationSettings.valid(response.body):
		response = VpnApiClient.Response.new(VpnApiClient.Outcome.UNKNOWN)
		_refresh()
	if not SD.finish(sent, _view, response):
		return
	_select_available_profile()
	if response.outcome != VpnApiClient.Outcome.OK:
		_complete_operation(response)
		if response.outcome == VpnApiClient.Outcome.REJECTED:
			_refresh()
		return
	_flush_preferences()


func _can_request(connection_command: bool = false) -> bool:
	if _api == null:
		_report_operation(VpnPresentation.error_message(Constants.ErrorCode.CONTROL_START_FAILED), Constants.ErrorCode.CONTROL_START_FAILED, connection_command)
		return false
	if not can_send():
		_report_operation(VpnPresentation.error_message(Constants.ErrorCode.CONTROL_UNAVAILABLE), Constants.ErrorCode.CONTROL_UNAVAILABLE, connection_command)
		return false
	return true


func _complete_operation(response: VpnApiClient.Response, connection_command: bool = false) -> void:
	if not _started or response.outcome == VpnApiClient.Outcome.CANCELLED:
		return
	_report_operation(VpnPresentation.error_message(response.error_code), response.error_code, connection_command)


func _report_operation(message: String, code: int = Constants.ErrorCode.NONE, connection_command: bool = false) -> void:
	if not message.is_empty():
		journal.record("command_failed", "ERROR", "COMMAND", "UI command failed or its outcome is unknown")
	SB.operation_finished.emit(message, code if code != Constants.ErrorCode.NONE or message.is_empty() else Constants.ErrorCode.UI_ACTION_FAILED, connection_command)


func _refresh() -> void:
	if not can_send():
		return
	# A fresh subscription always starts with the latest complete state.
	_close_subscription()
	_recovery_deadline = 0
	_begin_recovery()
	_subscribe()


func _close_transport() -> void:
	_started = false
	_view.stage = "closed"
	_recovery_deadline = 0
	_stop_after_sync = ""
	_set_power_intent(Constants.PowerIntent.NONE)
	_close_subscription()
	if _api != null:
		_cancel_permission_request()
		_api.close()
		_host.close()


func _subscribe() -> void:
	var connection: Dictionary = _host.connection()
	if connection.is_empty():
		_socket_at = Time.get_ticks_msec() + 100
		if not _host.ensure_started():
			_socket_at += 900
			_report_link_failure(VpnPresentation.error_message(Constants.ErrorCode.CONTROL_START_FAILED), Constants.ErrorCode.CONTROL_START_FAILED)
		return
	_api.set_connection(connection)
	_events = BackendEvents.new()
	_events.startup.connect(_on_startup)
	_events.failed.connect(_on_subscription_error)
	_events.ready.connect(_on_ready_view)
	_events.connection_changed.connect(_on_connection_changed)
	_events.profiles_changed.connect(_on_profiles_changed)
	_events.settings_changed.connect(_on_settings_changed)
	_events.traffic_changed.connect(SB.traffic_changed.emit)
	_events.routing_changed.connect(_on_routing_changed)
	_events.journal_changed.connect(_on_journal_changed)
	_events.reports_changed.connect(_on_reports_changed)
	_events.download_changed.connect(SB.app_update_download_changed.emit)
	_socket = BackendConnection.open_events(connection)
	_socket_deadline = Time.get_ticks_msec() + RECOVERY_MS
	if _socket == null:
		_subscription_failed()


func _poll_subscription(now: int) -> void:
	if _socket == null:
		return
	_socket.poll()
	if _socket.get_ready_state() == WebSocketPeer.STATE_CLOSED or (_socket_deadline > 0 and now >= _socket_deadline and _socket.get_available_packet_count() == 0):
		_subscription_failed()
		return
	for _index: int in 64:
		if _socket == null or _socket.get_available_packet_count() == 0:
			return
		if not _events.receive(BackendConnection.read_event(_socket)):
			_subscription_failed()
			return


func _subscription_failed() -> void:
	_unavailable()
	if _stopping:
		return
	_host.ensure_started()
	if not _socket_warning:
		_socket_warning = true
		journal.record("events_unavailable", "WARN", "WEBSOCKET", "WebSocket /events unavailable; reconnecting")


func _close_subscription() -> void:
	if _socket != null:
		_socket.close()
		_socket = null
	_socket_at = Time.get_ticks_msec() + 1000


func _select_available_profile() -> void:
	if _view.can_connect_profile(SD.selected_profile_id):
		return
	var available: Array[ProfileInfo] = _view.available_profiles()
	var selected: String = available[0].id if not available.is_empty() else ""
	if selected != SD.selected_profile_id:
		SD.use_fallback_profile(selected)


func _unavailable() -> void:
	_close_subscription()
	if _cancel_permission_request():
		_set_power_intent(Constants.PowerIntent.NONE)
	_begin_recovery()


func _begin_recovery() -> void:
	if _recovery_deadline == 0 and _view.sync_message.is_empty():
		_recovery_deadline = Time.get_ticks_msec() + RECOVERY_MS
		_set_stage("checking" if _view.received else "initializing")


func _report_link_failure(message: String, code: int = Constants.ErrorCode.CONTROL_UNAVAILABLE) -> void:
	_recovery_deadline = 0
	if _view.sync_error_code == code:
		return
	if code == Constants.ErrorCode.CONTROL_UNAVAILABLE:
		journal.record("control_unavailable", "WARN", "WEBSOCKET", "Timed out waiting for VPN state via WebSocket /events")
	else:
		journal.record("control_start_failed", "WARN", "APP", "VPN service startup failed")
	_set_stage("failed", message, code)


func _set_stage(stage: String, message: String = "", code: int = Constants.ErrorCode.NONE) -> void:
	if _view.stage == stage and _view.sync_error_code == code:
		return
	_view.stage = stage
	_finish_routing()
	_view.sync_message = message
	_view.sync_error_code = code
	SB.vpn_state_changed.emit(_view)
