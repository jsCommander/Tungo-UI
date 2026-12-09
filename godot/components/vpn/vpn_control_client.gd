class_name VpnControlClient extends Node

# --- Constants ---

const MAX_PENDING: int = 32
const REQUEST_TIMEOUT_MS: int = 15000
const HELLO_TIMEOUT_MS: int = 5000

# --- Signals ---

signal view_received(view: VpnView)
signal operation_completed(request_id: int, message: String)
signal link_lost(message: String)
signal synchronizing
signal diagnostic_recorded(level: String, component: String, message: String)
signal closed
signal apps_received(apps: Array[RoutingApp], message: String)
signal routing_saved(message: String)
signal logs_exported(message: String, kind: Constants.AlertKind)
signal client_events_saved(ids: Array[String], message: String)
signal settings_saved(settings: ApplicationSettings, message: String)
signal journal_received(page: JournalPage)
signal journal_query_failed(message: String)

# --- State ---

var _socket: WebSocketPeer
var _hello_sent: bool = false
var _host: VpnPlatformHost = VpnPlatformHost.new()
var _pending: Dictionary[int, Dictionary] = {}
var _next_id: int = 0
var _retry_at: int = 0
var _hello_deadline: int = 0
var _ready: bool = false
var _stopping: bool = false
var _instance: String = ""
var _revision: int = -1
var _started: bool = false
var _permission_requests: Dictionary[String, int] = {}
var _recovery_deadline: int = 0
var _link_error: String = ""
var _link_warning: bool = false
var _logs: Array[Dictionary] = []
var _log_revision: int = -1

# --- Lifecycle ---

func _process(_delta: float) -> void:
	if not _started:
		return
	var now: int = Time.get_ticks_msec()
	if _socket == null:
		if now >= _retry_at:
			_open_channel()
		_check_recovery(now)
		return
	_socket.poll()
	var state: WebSocketPeer.State = _socket.get_ready_state()
	if state == WebSocketPeer.STATE_CLOSED:
		_lost("Связь со службой управления VPN закрыта.", false)
		return
	if state != WebSocketPeer.STATE_OPEN:
		if now > _hello_deadline:
			_lost("Не удалось открыть связь со службой управления VPN.", false)
		_check_recovery(now)
		return
	if not _hello_sent:
		_hello_sent = true
		if not _send(_new_id(), "hello", {"api_version": 2}):
			return
	for _index: int in 64:
		if _socket.get_available_packet_count() == 0:
			break
		var packet: PackedByteArray = _socket.get_packet()
		if not _socket.was_string_packet():
			_lost("Служба управления VPN прислала неверный формат сообщения.")
			return
		var message: Variant = JSON.parse_string(packet.get_string_from_utf8())
		if not message is Dictionary:
			_lost("Служба управления VPN прислала некорректный JSON.")
			return
		_receive(message)
		if _socket == null:
			return
	if not _ready and now > _hello_deadline:
		_lost("VPN-служба не ответила на запрос состояния. Проверьте, работает ли сервис.")
		return
	for id: int in _pending.keys():
		if now > int(_pending[id]["deadline"]):
			var checking: bool = String(_pending[id]["command"]) in ["hello", "get_view"]
			_lost("VPN-служба не ответила на запрос состояния. Проверьте, работает ли сервис." if checking else "Ответ не получен: результат команды неизвестен. Запрос не будет повторён.")
			return
	_check_recovery(now)


func _exit_tree() -> void:
	close_transport()

# --- Handlers ---

func _on_permission_result(profile_id: String, granted: bool) -> void:
	if not _permission_requests.has(profile_id):
		return
	var id: int = _permission_requests[profile_id]
	_permission_requests.erase(profile_id)
	if granted:
		_send(id, "connect", {"profile_id": profile_id})
	else:
		operation_completed.emit(id, "Разрешение на VPN не предоставлено.")

# --- Public ---

func start(executable: String, fixture_directory: String = "", test_routing: bool = false) -> void:
	assert(not _started, "VpnControlClient.start must be called once")
	_host.configure(executable, fixture_directory, test_routing)
	_host.permission_result.connect(_on_permission_result)
	_host.apps_received.connect(apps_received.emit)
	_host.logs_exported.connect(logs_exported.emit)
	_started = true
	_begin_recovery()
	_open_channel()


func import_profile(content: String, profile_name: String = "") -> int:
	return _request("import_profile", {"name": profile_name, "content": content})


func import_file(path: String, profile_name: String = "") -> int:
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > 1024 * 1024:
		var id: int = _new_id()
		operation_completed.emit(id, "Не удалось прочитать конфигурацию (максимум 1 МиБ).")
		return id
	return import_profile(file.get_as_text(), profile_name)


func delete_profile(profile_id: String) -> int:
	return _request("delete_profile", {"profile_id": profile_id})


func connect_profile(profile_id: String) -> int:
	var id: int = _new_id()
	if not _ready or _stopping:
		operation_completed.emit(id, "Нет связи со службой управления VPN. Дождитесь восстановления связи.")
	elif _host.prepare_connect(profile_id):
		_send(id, "connect", {"profile_id": profile_id})
	elif not _permission_requests.has(profile_id):
		_permission_requests[profile_id] = id
	else:
		operation_completed.emit(id, "Запрос системного разрешения уже открыт.")
	return id


func disconnect_profile() -> int:
	return _request("disconnect", {})


func clear_logs() -> int:
	return _request("clear_logs", {})


func save_routing(settings: AppRoutingSettings, reset: bool = false) -> void:
	_request("set_routing", {"routing": settings.to_wire(), "reset_routing": reset})


func request_apps() -> void:
	_host.request_apps()


func export_logs(content: String) -> void:
	_host.export_logs(content)


func record_events(events: Array[Dictionary]) -> int:
	return _request("record_events", {"events": events})


func save_settings(settings: ApplicationSettings) -> int:
	return _request("set_settings", {"settings": settings.to_wire()})


func query_journal(query: JournalQuery) -> int:
	return _request("query_logs", {"query": query.to_wire()})


func refresh() -> void:
	if _ready:
		for pending: Dictionary in _pending.values():
			if String(pending["command"]) == "get_view":
				return
		_request("get_view", {})
	else:
		_retry_at = 0
		if not _link_warning:
			# Time spent suspended is not a failed foreground probe.
			_recovery_deadline = Time.get_ticks_msec() + HELLO_TIMEOUT_MS
		_host.ensure_started()


func display_scale() -> float:
	return _host.display_scale()


func shutdown() -> void:
	if _ready and not _stopping:
		_stopping = _send(_new_id(), "shutdown", {})
	else:
		operation_completed.emit(0, "Нельзя подтвердить отключение: нет связи со службой управления VPN.")


func close_transport() -> void:
	_started = false
	_ready = false
	_recovery_deadline = 0
	if _socket != null:
		_socket.close()
		_socket = null
	_hello_sent = false
	_host.close()

# --- Private ---

func _open_channel() -> void:
	_retry_at = Time.get_ticks_msec() + 1000
	var connection: Dictionary = _host.connection()
	if connection.is_empty():
		_retry_at = Time.get_ticks_msec() + 100
		if not _host.ensure_started():
			_started = false
			_report_link_failure("Не удалось запустить службу управления VPN. Проверьте комплектность сборки.")
		return
	_socket = WebSocketPeer.new()
	_socket.inbound_buffer_size = 8 * 1024 * 1024
	_socket.outbound_buffer_size = 4 * 1024 * 1024
	_socket.max_queued_packets = 64
	_socket.handshake_headers = PackedStringArray(["Authorization: Bearer " + String(connection["token"])])
	_hello_sent = false
	_hello_deadline = Time.get_ticks_msec() + HELLO_TIMEOUT_MS
	if _socket.connect_to_url(String(connection["endpoint"])) != OK:
		_lost("Не удалось открыть локальный канал VPN-службы.", false)


func _receive(message: Dictionary) -> void:
	if not message.get("type") is String or not message.get("command") is String or not message.get("body") is Dictionary:
		_lost("Нарушен формат сообщений службы управления VPN.")
		return
	var kind: String = message["type"]
	var command: String = message["command"]
	var body: Dictionary = message["body"]
	if kind == "event":
		if _ready and command == "view_changed":
			_apply_view(body)
		return
	var id: int = int(message.get("id", 0))
	if kind != "response" or not _pending.has(id) or String(_pending[id]["command"]) != command:
		_lost("Нарушен протокол ответов службы управления VPN.")
		return
	var pending: Dictionary = _pending[id]
	_pending.erase(id)
	var status: String = String(message.get("status", ""))
	if status == "failed":
		if command == "query_logs":
			journal_query_failed.emit(str(body["message"]))
			return
		if command == "record_events":
			client_events_saved.emit(_event_ids(pending), str(body["message"]))
			return
		if command == "set_settings":
			settings_saved.emit(null, str(body["message"]))
			refresh()
			return
		if command == "shutdown":
			_stopping = false
		if command in ["hello", "get_view"]:
			_lost(String(body["message"]))
		else:
			operation_completed.emit(id, String(body["message"]))
			if command == "set_routing":
				routing_saved.emit(String(body["message"]))
		return
	if status not in ["ok", "accepted"]:
		_lost("Служба управления VPN прислала неизвестный результат команды.")
		return
	if command == "hello":
		_ready = true
		diagnostic_recorded.emit("INFO", "TRANSPORT", "WebSocket открыт. Версия управления VPN подтверждена")
		_apply_view(body)
	elif command == "get_view":
		_apply_view(body)
	elif command == "shutdown":
		close_transport()
		closed.emit()
	elif command == "set_routing":
		_apply_view(body)
		routing_saved.emit("")
		operation_completed.emit(id, "")
	elif command == "record_events":
		client_events_saved.emit(_event_ids(pending), "")
	elif command == "set_settings":
		settings_saved.emit(ApplicationSettings.from_wire(body), "")
	elif command == "query_logs":
		journal_received.emit(JournalPage.from_wire(body, JournalQuery.from_wire(pending["query"])))
	else:
		operation_completed.emit(id, "")


func _apply_view(body: Dictionary) -> void:
	_recovery_deadline = 0
	_link_error = ""
	_link_warning = false
	var instance: String = String(body["instance_id"])
	var revision: int = int(body["revision"])
	if instance == _instance and revision <= _revision:
		return
	if instance != _instance:
		_logs.clear()
		_log_revision = -1
	_instance = instance
	_revision = revision
	var data: Dictionary = body["view"]
	var log_revision: int = int(data.get("log_revision", 0))
	if data.has("logs") or log_revision != _log_revision:
		_logs.clear()
		for entry: Dictionary in data.get("logs", []):
			_logs.append(entry)
	_log_revision = log_revision
	var complete: Dictionary = data.duplicate()
	complete["logs"] = _logs
	view_received.emit(VpnView.from_wire(complete))


func _lost(message: String, confirmed_failure: bool = true) -> void:
	_link_error = message
	_begin_recovery()
	_ready = false
	_stopping = false
	_revision = -1
	if _socket != null:
		_socket.close()
		_socket = null
	_hello_sent = false
	for id: int in _pending.keys():
		if String(_pending[id]["command"]) == "query_logs":
			journal_query_failed.emit("")
			continue
		if String(_pending[id]["command"]) == "record_events":
			client_events_saved.emit(_event_ids(_pending[id]), "Связь со службой потеряна.")
			continue
		if String(_pending[id]["command"]) == "set_settings":
			# A foreground probe has a grace period. Reconcile preferences with
			# the next authoritative view instead of flashing a second error.
			settings_saved.emit(null, "")
			continue
		if String(_pending[id]["command"]) == "set_routing":
			routing_saved.emit("Результат сохранения неизвестен. Дождитесь сверки со службой.")
		if String(_pending[id]["command"]) not in ["hello", "get_view"]:
			operation_completed.emit(id, "outcome_unknown: " + message)
	_pending.clear()
	for id: int in _permission_requests.values():
		operation_completed.emit(id, "Операция отменена: связь со службой управления VPN потеряна.")
	_permission_requests.clear()
	_retry_at = Time.get_ticks_msec() + 1000
	if confirmed_failure:
		_report_link_failure(message)
	_host.ensure_started()


func _begin_recovery() -> void:
	if _recovery_deadline == 0:
		_recovery_deadline = Time.get_ticks_msec() + HELLO_TIMEOUT_MS
		if not _link_warning:
			synchronizing.emit()


func _check_recovery(now: int) -> void:
	if not _ready and _recovery_deadline > 0 and now >= _recovery_deadline:
		_report_link_failure(_link_error if not _link_error.is_empty() else "VPN-служба не ответила на запрос состояния. Проверьте, работает ли сервис.")


func _report_link_failure(message: String) -> void:
	if _link_warning:
		return
	_link_warning = true
	diagnostic_recorded.emit("WARN", "TRANSPORT", message)
	link_lost.emit(message)


func _request(command: String, body: Dictionary) -> int:
	var id: int = _new_id()
	if not _ready or _stopping:
		_reject_request(id, command, body, "Нет связи со службой управления VPN. Дождитесь восстановления связи.")
		if command == "set_routing":
			routing_saved.emit("Нет связи с VPN-службой.")
	else:
		_send(id, command, body)
	return id


func _send(id: int, command: String, body: Dictionary) -> bool:
	if _pending.size() >= MAX_PENDING and command in ["hello", "get_view"]:
		return false
	var message: String = JSON.stringify({"type": "request", "id": id, "command": command, "body": body})
	if _socket == null or _socket.get_ready_state() != WebSocketPeer.STATE_OPEN or _pending.size() >= MAX_PENDING or _socket.send_text(message) != OK:
		if command in ["hello", "get_view"]:
			_lost("Не удалось запросить состояние VPN-службы.", false)
		else:
			_reject_request(id, command, body, "Клиент управления VPN занят или соединение закрыто.")
		if command == "set_routing":
			routing_saved.emit("Не удалось отправить настройки маршрутизации.")
		return false
	var event_ids: Array[String] = []
	for event: Dictionary in body.get("events", []):
		event_ids.append(str(event["id"]))
	_pending[id] = {"command": command, "event_ids": event_ids, "query": body.get("query", {}), "deadline": Time.get_ticks_msec() + (45000 if command in ["shutdown", "apply_routing"] else REQUEST_TIMEOUT_MS)}
	return true


func _new_id() -> int:
	_next_id += 1
	return _next_id


func _event_ids(pending: Dictionary) -> Array[String]:
	var result: Array[String] = []
	for id: String in pending.get("event_ids", []):
		result.append(id)
	return result


func _reject_request(id: int, command: String, body: Dictionary, message: String) -> void:
	if command == "record_events":
		var ids: Array[String] = []
		for event: Dictionary in body.get("events", []):
			ids.append(str(event["id"]))
		client_events_saved.emit(ids, message)
	elif command == "set_settings":
		settings_saved.emit(null, message)
	elif command == "query_logs":
		journal_query_failed.emit(message)
	else:
		operation_completed.emit(id, message)
