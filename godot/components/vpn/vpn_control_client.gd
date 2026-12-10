class_name VpnControlClient extends Node

# --- Constants ---

const MAX_PENDING: int = 32
const RECOVERY_MS: int = 5000
const ROUTES: Dictionary = {
	"get_view": [HTTPClient.METHOD_GET, "/state"],
	"query_journal": [HTTPClient.METHOD_GET, "/journal"],
	"export_journal": [HTTPClient.METHOD_GET, "/journal/export"],
	"import_profile": [HTTPClient.METHOD_POST, "/profiles"],
	"delete_profile": [HTTPClient.METHOD_DELETE, "/profiles/"],
	"connect": [HTTPClient.METHOD_POST, "/connect"],
	"disconnect": [HTTPClient.METHOD_POST, "/disconnect"],
	"clear_journal": [HTTPClient.METHOD_DELETE, "/journal"],
	"record_events": [HTTPClient.METHOD_POST, "/journal/events"],
	"set_settings": [HTTPClient.METHOD_PUT, "/settings"],
	"set_routing": [HTTPClient.METHOD_PUT, "/routing"],
	"shutdown": [HTTPClient.METHOD_POST, "/shutdown"],
}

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
signal journal_query_failed(query: JournalQuery, message: String)
signal journal_export_ready(content: String, message: String)

# --- State ---

var _socket: WebSocketPeer
var _connection: Dictionary = {}
var _host: VpnPlatformHost = VpnPlatformHost.new()
var _pending: Dictionary[int, Dictionary] = {}
var _writes: Array[int] = []
var _write_id: int = 0
var _next_id: int = 0
var _probe_id: int = 0
var _probe_at: int = 0
var _socket_at: int = 0
var _socket_deadline: int = 0
var _ready: bool = false
var _stopping: bool = false
var _instance: String = ""
var _revision: int = -1
var _wire_view: Dictionary = {}
var _started: bool = false
var _permission_requests: Dictionary[String, int] = {}
var _recovery_deadline: int = 0
var _link_warning: bool = false

# --- Lifecycle ---

func _process(_delta: float) -> void:
	if not _started:
		return
	var now: int = Time.get_ticks_msec()
	if not _stopping and _probe_id == 0 and now >= _probe_at and (not _ready or _socket == null):
		_probe()
	if _ready and not _stopping and _socket == null and now >= _socket_at:
		_subscribe()
	_poll_subscription(now)
	if not _ready and _recovery_deadline > 0 and now >= _recovery_deadline:
		_report_link_failure("VPN-служба не ответила на запрос состояния. Проверьте, работает ли сервис.")


func _exit_tree() -> void:
	close_transport()

# --- Handlers ---

func _on_permission_result(profile_id: String, granted: bool) -> void:
	if not _permission_requests.has(profile_id):
		return
	var id: int = _permission_requests[profile_id]
	_permission_requests.erase(profile_id)
	if granted and _ready and not _stopping:
		_send(id, "connect", {"profile_id": profile_id})
	elif granted:
		operation_completed.emit(id, "Нет связи со службой управления VPN.")
	else:
		operation_completed.emit(id, "Разрешение на VPN не предоставлено.")


func _on_http_completed(result: int, code: int, _headers: PackedStringArray, raw: PackedByteArray, id: int) -> void:
	if not _pending.has(id):
		return
	var pending: Dictionary = _pending[id]
	_pending.erase(id)
	var request: HTTPRequest = pending.get("request")
	if request != null:
		request.queue_free()
	var command: String = pending["command"]
	if command == "export_journal" and result == HTTPRequest.RESULT_SUCCESS and code == 200 and pending["token"] == _connection.get("token"):
		journal_export_ready.emit(raw.get_string_from_utf8(), "")
		return
	var data: Variant = _decode_json(raw) if result == HTTPRequest.RESULT_SUCCESS else null
	var received: bool = result == HTTPRequest.RESULT_SUCCESS and pending["token"] == _connection.get("token") and data is Dictionary
	var confirmed: bool = received and code in [200, 202]
	if command == "get_view":
		_probe_id = 0
		if not confirmed or not _is_snapshot(data):
			_unavailable()
			_host.ensure_started()
			return
		var recovered: bool = not _ready
		_ready = true
		_recovery_deadline = 0
		_link_warning = false
		if recovered:
			diagnostic_recorded.emit("INFO", "TRANSPORT", "Локальный API управления VPN доступен")
		_apply_view(data, recovered or bool(pending["force"]))
		return
	if not confirmed:
		var message: String = str(data.get("message", "Запрос отклонён VPN-службой.")) if received else "Ответ не получен: результат команды неизвестен. Запрос не будет повторён."
		_handle_failure(id, pending, message, received)
	else:
		match command:
			"shutdown":
				close_transport()
				closed.emit()
			"set_routing":
				if _ready:
					_apply_view(data)
				routing_saved.emit("")
				operation_completed.emit(id, "")
			"record_events":
				client_events_saved.emit(_event_ids(pending), "")
			"set_settings":
				settings_saved.emit(ApplicationSettings.from_wire(data), "")
			"query_journal":
				journal_received.emit(JournalPage.from_wire(data, pending["body"]["query"]))
			_:
				operation_completed.emit(id, "")
	if id == _write_id:
		_advance_writes(received)

# --- Public ---

func start(executable: String, fixture_directory: String = "", test_routing: bool = false) -> void:
	assert(not _started, "VpnControlClient.start must be called once")
	_host.configure(executable, fixture_directory, test_routing)
	_host.permission_result.connect(_on_permission_result)
	_host.apps_received.connect(apps_received.emit)
	_host.logs_exported.connect(logs_exported.emit)
	_started = true
	_begin_recovery()
	_probe()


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
	return _request("clear_journal", {})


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
	return _request("query_journal", {"query": query})


func export_journal(query: JournalQuery) -> void:
	_request("export_journal", {"query": query})


func refresh() -> void:
	if not _started or _stopping:
		return
	if not _ready and not _link_warning:
		# Time spent suspended is not a failed foreground probe.
		_recovery_deadline = Time.get_ticks_msec() + RECOVERY_MS
	if _probe_id == 0:
		_probe(true)
	elif _pending.has(_probe_id):
		_pending[_probe_id]["force"] = true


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
	_close_subscription()
	for pending: Dictionary in _pending.values():
		var request: HTTPRequest = pending.get("request")
		if request != null:
			request.cancel_request()
			request.queue_free()
	_pending.clear()
	_writes.clear()
	_write_id = 0
	_host.close()

# --- Private ---

func _probe(force: bool = false) -> void:
	_probe_at = Time.get_ticks_msec() + 1000
	var connection: Dictionary = _host.connection()
	if connection.is_empty():
		_unavailable()
		_probe_at = Time.get_ticks_msec() + 100
		if not _host.ensure_started():
			_started = false
			_report_link_failure("Не удалось запустить службу управления VPN. Проверьте комплектность сборки.")
		return
	if connection != _connection:
		_connection = connection
		_close_subscription()
		_socket_at = 0
	_probe_id = _new_id()
	_send(_probe_id, "get_view", {})
	_pending[_probe_id]["force"] = force


func _subscribe() -> void:
	_socket = WebSocketPeer.new()
	_socket.inbound_buffer_size = 8 * 1024 * 1024
	_socket.max_queued_packets = 64
	_socket.handshake_headers = PackedStringArray(["Authorization: Bearer " + String(_connection["token"])])
	_socket_deadline = Time.get_ticks_msec() + RECOVERY_MS
	var url: String = "ws://" + String(_connection["endpoint"]).trim_prefix("http://") + "/events"
	if _socket.connect_to_url(url) != OK:
		_close_subscription()


func _poll_subscription(now: int) -> void:
	if _socket == null:
		return
	_socket.poll()
	if _socket.get_ready_state() == WebSocketPeer.STATE_CLOSED or (_socket_deadline > 0 and now >= _socket_deadline):
		_close_subscription()
		return
	for _index: int in 64:
		if _socket.get_available_packet_count() == 0:
			return
		var packet: PackedByteArray = _socket.get_packet()
		var message: Variant = _decode_json(packet) if _socket.was_string_packet() else null
		if not message is Dictionary or (not _is_snapshot(message) and (_socket_deadline > 0 or not message.get("stats") is Dictionary)):
			_close_subscription()
			return
		_socket_deadline = 0
		if _ready:
			_apply_view(message)


func _close_subscription() -> void:
	if _socket != null:
		_socket.close()
		_socket = null
	_socket_at = Time.get_ticks_msec() + 1000
	_probe_at = 0


func _decode_json(bytes: PackedByteArray) -> Variant:
	var parser: JSON = JSON.new()
	return parser.data if parser.parse(bytes.get_string_from_utf8()) == OK else null


func _is_snapshot(body: Dictionary) -> bool:
	return body.get("view") is Dictionary and not str(body.get("instance_id", "")).is_empty() and int(body.get("revision", 0)) > 0


func _apply_view(body: Dictionary, force: bool = false) -> void:
	var instance: String = str(body.get("instance_id", ""))
	var revision: int = int(body.get("revision", 0))
	if instance.is_empty() or revision < 1:
		return
	if instance == _instance and revision <= _revision:
		if force:
			_emit_view()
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
	_emit_view()


func _emit_view() -> void:
	var view: VpnView = VpnView.from_wire(_wire_view)
	view.instance_id = _instance
	view_received.emit(view)


func _unavailable() -> void:
	_ready = false
	_close_subscription()
	_probe_at = Time.get_ticks_msec() + 1000
	_permission_requests.clear()
	_begin_recovery()


func _begin_recovery() -> void:
	if _recovery_deadline == 0:
		_recovery_deadline = Time.get_ticks_msec() + RECOVERY_MS
		if not _link_warning:
			synchronizing.emit()


func _report_link_failure(message: String) -> void:
	if _link_warning:
		return
	_link_warning = true
	diagnostic_recorded.emit("WARN", "TRANSPORT", message)
	link_lost.emit(message)


func _handle_failure(id: int, pending: Dictionary, message: String, received: bool) -> void:
	var command: String = pending["command"]
	match command:
		"query_journal":
			journal_query_failed.emit(pending["body"]["query"], message if received else "Не удалось получить журнал VPN.")
		"export_journal":
			journal_export_ready.emit("", message if received else "Не удалось выгрузить журнал VPN.")
		"record_events":
			client_events_saved.emit(_event_ids(pending), message)
		"set_settings":
			settings_saved.emit(null, message if received else "")
		_:
			if command == "shutdown":
				_stopping = false
			operation_completed.emit(id, message if received else "outcome_unknown: " + message)
			if command == "set_routing":
				routing_saved.emit(message)
	if not received or command == "set_settings":
		refresh()


func _request(command: String, body: Dictionary) -> int:
	var id: int = _new_id()
	if not _ready or _stopping:
		_reject_request.call_deferred(id, command, body, "Нет связи со службой управления VPN. Дождитесь восстановления связи.")
	else:
		_send(id, command, body)
	return id


func _send(id: int, command: String, body: Dictionary) -> bool:
	if command != "get_view" and _pending.size() >= MAX_PENDING:
		_reject_request.call_deferred(id, command, body, "Клиент управления VPN занят.")
		return false
	_pending[id] = {"command": command, "body": body, "token": _connection["token"]}
	if ROUTES[command][0] == HTTPClient.METHOD_GET:
		_dispatch(id)
	elif _write_id == 0:
		_write_id = id
		_dispatch(id)
	else:
		_writes.append(id)
	return true


func _dispatch(id: int) -> void:
	var pending: Dictionary = _pending[id]
	var command: String = pending["command"]
	var body: Dictionary = pending["body"]
	var method: HTTPClient.Method = ROUTES[command][0]
	var path: String = ROUTES[command][1]
	var payload: String = ""
	if command == "delete_profile":
		path += String(body["profile_id"]).uri_encode()
	elif command in ["query_journal", "export_journal"]:
		var query: JournalQuery = body["query"]
		path += query.parameters()
	elif not body.is_empty():
		payload = JSON.stringify(body)
	var request: HTTPRequest = HTTPRequest.new()
	request.timeout = 45.0 if command in ["shutdown", "export_journal"] else (5.0 if command == "get_view" else 15.0)
	request.body_size_limit = -1 if command == "export_journal" else 8 * 1024 * 1024
	request.max_redirects = 0
	add_child(request)
	request.request_completed.connect(_on_http_completed.bind(id))
	pending["request"] = request
	var token: String = pending["token"]
	var headers: PackedStringArray = ["Authorization: Bearer " + token, "Content-Type: application/json"]
	var error: Error = request.request(String(_connection["endpoint"]) + path, headers, method, payload)
	if error != OK:
		_on_http_completed.call_deferred(HTTPRequest.RESULT_CANT_CONNECT, 0, PackedStringArray(), PackedByteArray(), id)


func _advance_writes(previous_answered: bool) -> void:
	_write_id = 0
	# Don't send queued mutations to a replacement backend or after an unknown outcome.
	while not _writes.is_empty():
		var next: int = _writes.pop_front()
		var pending: Dictionary = _pending[next]
		if previous_answered and _ready and pending["token"] == _connection["token"]:
			_write_id = next
			_dispatch(next)
			return
		_pending.erase(next)
		var command: String = pending["command"]
		var message: String = "" if command == "set_settings" else "Команда не отправлена: требуется сверка состояния VPN-службы."
		_reject_request.call_deferred(next, command, pending["body"], message)


func _new_id() -> int:
	_next_id += 1
	return _next_id


func _event_ids(pending: Dictionary) -> Array[String]:
	var result: Array[String] = []
	for event: Dictionary in pending["body"].get("events", []):
		result.append(str(event["id"]))
	return result


func _reject_request(id: int, command: String, body: Dictionary, message: String) -> void:
	if not _started:
		return
	if command == "record_events":
		var ids: Array[String] = []
		for event: Dictionary in body.get("events", []):
			ids.append(str(event["id"]))
		client_events_saved.emit(ids, message)
	elif command == "set_settings":
		settings_saved.emit(null, message)
	elif command == "query_journal":
		journal_query_failed.emit(body["query"], message)
	elif command == "export_journal":
		journal_export_ready.emit("", message)
	else:
		if command == "shutdown":
			_stopping = false
		operation_completed.emit(id, message)
		if command == "set_routing":
			routing_saved.emit(message)
