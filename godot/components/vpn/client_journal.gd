class_name ClientJournal extends Node

class EngineErrors extends Logger:
	signal recorded(detail: String)

	func _log_error(function: String, file: String, line: int, code: String,
			rationale: String, _editor_notify: bool, error_type: int,
			script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type == Logger.ERROR_TYPE_WARNING:
			return
		var detail: String = "type=%d file=%s line=%d function=%s" % [error_type, file, line, function]
		if not code.is_empty():
			detail += " · " + code
		if not rationale.is_empty() and rationale != code:
			detail += " · " + rationale
		for trace: ScriptBacktrace in script_backtraces:
			for index: int in range(trace.get_frame_count()):
				detail += "\n  at %s (%s:%d)" % [trace.get_frame_function(index), trace.get_frame_file(index), trace.get_frame_line(index)]
		recorded.emit.call_deferred(detail)

# --- Constants ---

const CRASH_MARKER: String = "user://ui-crash.timestamp"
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

# --- Signals ---

signal operation_finished(response: VpnApiClient.Response)
signal batch_finished

# --- State ---

var _api: VpnApiClient
var _host: VpnPlatformHost
var entries: Array[JournalEntry] = []
var app_started_at: String = JournalEntry.timestamp(Time.get_unix_time_from_system() - Time.get_ticks_usec() / 1000000.0)

var _event_prefix: String = "%d-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec(), randi()]
var _event_sequence: int = 0
var _events_inflight: bool = false
var _events_failed: bool = false
var _clearing_journal: bool = false
var _engine_errors: EngineErrors

# --- Lifecycle ---

func _ready() -> void:
	if not OS.get_cmdline_user_args().has("--test-profile"):
		_engine_errors = EngineErrors.new()
		_engine_errors.recorded.connect(_on_engine_error)
		OS.add_logger(_engine_errors)
		if not OS.has_feature("android") and FileAccess.file_exists(CRASH_MARKER):
			var stamp: int = FileAccess.get_file_as_string(CRASH_MARKER).to_int()
			if stamp >= 1577836800000 and stamp <= int(Time.get_unix_time_from_system() * 1000):
				var crash: JournalEntry = JournalEntry.local("UI", "ERROR", "GODOT", "Interface process crashed")
				crash.client_id = "ui-crash-%d" % stamp
				crash.event_code = "engine_crash"
				crash.event_detail = Time.get_datetime_string_from_unix_time(int(stamp / 1000.0)) + ".%03dZ" % (stamp % 1000)
				entries.append(crash)
	SB.journal_ui_event.connect(_on_journal_ui_event)
	SB.journal_clear_requested.connect(_on_journal_clear_requested)
	SB.journal_save_requested.connect(_on_journal_save_requested)
	SB.journal_requested.connect(_on_journal_requested)
	SB.journal_export_requested.connect(_on_journal_export_requested)


func _notification(what: int) -> void:
	if what == NOTIFICATION_CRASH and _engine_errors != null and not OS.has_feature("android"):
		var marker: FileAccess = FileAccess.open(CRASH_MARKER, FileAccess.WRITE)
		if marker != null:
			marker.store_string(str(int(Time.get_unix_time_from_system() * 1000)))
			marker.close()


func _exit_tree() -> void:
	if _engine_errors != null:
		OS.remove_logger(_engine_errors)

# --- Handlers ---

func _on_engine_error(detail: String) -> void:
	record("engine_error", "ERROR", "GODOT", "Engine error", detail)


func _on_journal_ui_event(code: String, component: String, message: String) -> void:
	var detail: String = "version=" + Constants.VERSION if code == "app_opened" else ""
	record(code, "INFO", component, message, detail)


func _on_journal_clear_requested() -> void:
	if _clearing_journal or not VpnControl.can_send():
		return
	_clearing_journal = true
	var last_entry: JournalEntry = entries.back() if not entries.is_empty() else null
	if _events_inflight:
		var instance: String = VpnControl.view.instance_id
		await batch_finished
		if not VpnControl.can_send() or instance != VpnControl.view.instance_id:
			_clearing_journal = false
			operation_finished.emit(VpnApiClient.Response.new(VpnApiClient.Outcome.NOT_SENT))
			_flush_events()
			return
	var response: VpnApiClient.Response = await _api.request(HTTPClient.METHOD_DELETE, "/journal")
	_clearing_journal = false
	if response.outcome == VpnApiClient.Outcome.OK:
		# Events recorded during the request have not been submitted yet.
		var removed: int = entries.find(last_entry) + 1
		if removed > 0:
			entries = entries.slice(removed)
		if _engine_errors != null and FileAccess.file_exists(CRASH_MARKER):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(CRASH_MARKER))
		SB.journal_local_entries_changed.emit()
	operation_finished.emit(response)
	_flush_events()


func _on_journal_save_requested(content: String, filename: String) -> void:
	if _api == null:
		_on_journal_save_finished("Не удалось открыть сохранение логов.", Constants.AlertKind.ERROR, "journal_export_unavailable", "VPN API client is unavailable")
	else:
		_host.save_journal(content, filename)


func _on_journal_save_finished(message: String, kind: Constants.AlertKind, diagnostic: String, detail: String) -> void:
	record_save(diagnostic, detail)
	SB.journal_save_finished.emit(message, kind)


func _on_journal_requested(query: JournalQuery) -> void:
	if not VpnControl.can_send():
		SB.journal_query_failed.emit(query, "")
		return
	var response: VpnApiClient.Response = await _api.request(HTTPClient.METHOD_GET, "/journal" + query.parameters(app_started_at))
	match response.outcome:
		VpnApiClient.Outcome.OK:
			var page: JournalPage = JournalPage.from_wire(response.body, query)
			if page == null:
				SB.journal_query_failed.emit(query, "Не удалось получить логи VPN.")
			else:
				SB.journal_received.emit(page)
		VpnApiClient.Outcome.CANCELLED:
			return
		_:
			var message: String = "Не удалось получить логи VPN." if response.outcome == VpnApiClient.Outcome.UNKNOWN else VpnPresentation.error_message(response.error_code)
			SB.journal_query_failed.emit(query, message)


func _on_journal_export_requested(period: Constants.JournalExportPeriod) -> void:
	if not VpnControl.can_send():
		record("journal_export_unavailable", "WARN", "JOURNAL", JOURNAL_SAVE_DIAGNOSTICS["journal_export_unavailable"])
		SB.journal_export_ready.emit("", "Логи VPN-службы недоступны.")
		return
	var path: String = "/journal/export?" + JournalQuery.period_parameters(period, app_started_at)
	var instance: String = VpnControl.view.instance_id
	var response: VpnApiClient.Response = await _api.request(HTTPClient.METHOD_GET, path, {}, 45.0, true)
	# Retry a broken read once, never a rejected export or a database timeout.
	if VpnControl.can_send() and instance == VpnControl.view.instance_id and response.transport_result in [
		HTTPRequest.RESULT_CANT_CONNECT, HTTPRequest.RESULT_CONNECTION_ERROR, HTTPRequest.RESULT_NO_RESPONSE,
	]:
		var detail: String = response.diagnostic
		response = await _api.request(HTTPClient.METHOD_GET, path, {}, 45.0, true)
		if response.outcome in [VpnApiClient.Outcome.REJECTED, VpnApiClient.Outcome.UNKNOWN]:
			response.diagnostic = "First attempt: %s; retry: %s" % [detail, response.diagnostic]
	match response.outcome:
		VpnApiClient.Outcome.OK:
			SB.journal_export_ready.emit(response.body, "")
		VpnApiClient.Outcome.CANCELLED:
			SB.journal_export_ready.emit("", "Экспорт логов отменён.")
		_:
			var message: String = VpnPresentation.error_message(response.error_code)
			if response.outcome == VpnApiClient.Outcome.REJECTED:
				record("journal_export_rejected", "WARN", "JOURNAL", "The VPN service rejected the journal export", response.diagnostic)
				message = "%s (%s)" % [message, VpnPresentation.error_identifier(response.error_code)]
			elif response.transport_result == HTTPRequest.RESULT_TIMEOUT:
				record("journal_export_timeout", "WARN", "JOURNAL", "Timed out waiting for the local VPN service to export the journal", response.diagnostic)
				message = "Служба VPN не успела выгрузить журнал. Попробуйте выбрать более короткий период."
			elif response.outcome == VpnApiClient.Outcome.UNKNOWN:
				record("journal_export_read_failed", "WARN", "JOURNAL", "Could not read the journal export from the VPN service", response.diagnostic)
				message = "Не удалось получить журнал от локальной службы VPN. Попробуйте выгрузить его ещё раз."
			else:
				record("journal_export_unavailable", "WARN", "JOURNAL", JOURNAL_SAVE_DIAGNOSTICS["journal_export_unavailable"])
			SB.journal_export_ready.emit("", message)

# --- Public ---

func configure(api: VpnApiClient, host: VpnPlatformHost) -> void:
	_api = api
	_host = host
	_host.journal_save_finished.connect(_on_journal_save_finished)


func record_save(code: String, detail: String) -> void:
	if code == "journal_export_saved":
		record(code, "INFO", "JOURNAL", "Journal export saved", detail)
	elif JOURNAL_SAVE_DIAGNOSTICS.has(code):
		record(code, "WARN", "JOURNAL", JOURNAL_SAVE_DIAGNOSTICS[code], detail)


func record(code: String, level: String, component: String, message: String, detail: String = "") -> void:
	var text: String = message if detail.is_empty() else "%s: %s" % [message, detail]
	var entry: JournalEntry = JournalEntry.local("UI", level, component, text)
	entry.event_code = code
	entry.event_detail = detail
	_append_local(entry)


func resume(storage_available: bool) -> void:
	if storage_available:
		_events_failed = false
	_flush_events()

# --- Private ---

func _append_local(entry: JournalEntry) -> void:
	_event_sequence += 1
	entry.client_id = "%s-%d" % [_event_prefix, _event_sequence]
	entries.append(entry)
	if entries.size() > 500:
		entries.pop_front()
	SB.journal_local_entries_changed.emit()
	_flush_events()


func _flush_events() -> void:
	if not VpnControl.can_send() or _events_inflight or _events_failed or _clearing_journal:
		return
	var events: Array[Dictionary] = []
	var ids: Array[String] = []
	for entry: JournalEntry in entries:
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
	var response: VpnApiClient.Response = await _api.request(HTTPClient.METHOD_POST, "/journal/events", {"events": events})
	_events_inflight = false
	if response.outcome != VpnApiClient.Outcome.OK:
		_events_failed = true
		for entry: JournalEntry in entries:
			if ids.has(entry.client_id):
				entry.submitted = false
	else:
		for id: String in ids:
			if id.begins_with("ui-crash-"):
				DirAccess.remove_absolute(ProjectSettings.globalize_path(CRASH_MARKER))
	batch_finished.emit()
	_flush_events()
