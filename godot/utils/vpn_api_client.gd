class_name VpnApiClient extends Node

# --- Enums ---

enum Outcome { OK, REJECTED, NOT_SENT, BUSY, UNKNOWN, CANCELLED }

# --- Constants ---

const MAX_PENDING: int = 32
const MAX_RESPONSE_BYTES: int = 8 * 1024 * 1024

class Response extends RefCounted:
	var outcome: Outcome
	var message: String
	var body: Variant
	var error_code: int
	var transport_result: int = HTTPRequest.RESULT_SUCCESS
	var diagnostic: String = ""

	func _init(result: Outcome, detail: String = "", data: Variant = null, code: int = Constants.ErrorCode.NONE) -> void:
		outcome = result
		message = detail
		body = data
		error_code = code


class Exchange extends RefCounted:
	signal finished(response: Response)

	var connection: Dictionary
	var method: HTTPClient.Method
	var path: String
	var payload: String
	var timeout: float
	var text_response: bool
	var start_error: Error = OK

# --- State ---

var _connection: Dictionary = {}
var _synchronized: bool = false
var _closed: bool = false
var _inflight: Dictionary[Exchange, HTTPRequest] = {}
var _writes: Array[Exchange] = []
var _active_write: Exchange

# --- Handlers ---

func _on_request_completed(result: int, code: int, _headers: PackedStringArray, raw: PackedByteArray, exchange: Exchange) -> void:
	if not _inflight.has(exchange):
		return
	var request: HTTPRequest = _inflight[exchange]
	_inflight.erase(exchange)
	request.queue_free()

	var response: Response = _read_response(result, code, raw, exchange)
	if _active_write == exchange and response.outcome == Outcome.UNKNOWN and exchange.connection == _connection:
		_synchronized = false
	exchange.finished.emit(response)
	if _active_write == exchange:
		_active_write = null
		_advance_writes(response.outcome in [Outcome.OK, Outcome.REJECTED])

# --- Public ---

func set_connection(connection: Dictionary) -> void:
	if connection != _connection:
		_connection = connection
		_synchronized = false


func set_synchronized(value: bool) -> void:
	_synchronized = value


func get_state() -> Response:
	return await _request(HTTPClient.METHOD_GET, "/state", {}, 5.0, false, true)


func add_profile(content: String, profile_name: String) -> Response:
	return await _request(HTTPClient.METHOD_POST, "/profiles", {"name": profile_name, "content": content})


func delete_profile(profile_id: String) -> Response:
	return await _request(HTTPClient.METHOD_DELETE, "/profiles/" + profile_id.uri_encode())


func update_profile(profile_id: String, profile_name: String, content: String) -> Response:
	return await _request(HTTPClient.METHOD_PATCH, "/profiles/" + profile_id.uri_encode(), {"name": profile_name, "content": content})


func connect_profile(profile_id: String) -> Response:
	return await _request(HTTPClient.METHOD_POST, "/connect", {"profile_id": profile_id})


func tunnel_service_status() -> Response:
	return await _request(HTTPClient.METHOD_GET, "/tunnel-service")


func install_tunnel_service() -> Response:
	return await _request(HTTPClient.METHOD_POST, "/tunnel-service", {}, 135.0, false, false, true)


func cancel_queued_connect() -> bool:
	for index: int in _writes.size():
		var exchange: Exchange = _writes[index]
		if exchange.path == "/connect":
			_writes.remove_at(index)
			exchange.finished.emit(Response.new(Outcome.CANCELLED))
			return true
	return false


func disconnect_profile() -> Response:
	return await _request(HTTPClient.METHOD_POST, "/disconnect")


func check_availability(request_id: String) -> Response:
	return await _request(HTTPClient.METHOD_POST, "/availability/check?request_id=" + request_id.uri_encode())


func save_settings(settings: ApplicationSettings) -> Response:
	return await _request(HTTPClient.METHOD_PUT, "/settings", {"settings": settings.to_wire()})


func save_routing(settings: AppRoutingSettings, reset: bool) -> Response:
	return await _request(HTTPClient.METHOD_PUT, "/routing", {"routing": settings.to_wire(), "reset_routing": reset})


func get_journal(query: JournalQuery) -> Response:
	return await _request(HTTPClient.METHOD_GET, "/journal" + query.parameters())


func export_journal(period: Constants.JournalExportPeriod) -> Response:
	var key: String = Constants.JOURNAL_EXPORT_PERIODS[period]
	var path: String = "/journal/export?period=" + key
	var connection: Dictionary = _connection
	var response: Response = await _request(HTTPClient.METHOD_GET, path, {}, 45.0, true)
	# The export only reads the journal. Recover once from a broken local
	# connection without repeating a rejected or slow database export.
	if connection == _connection and response.transport_result in [
		HTTPRequest.RESULT_CANT_CONNECT, HTTPRequest.RESULT_CONNECTION_ERROR, HTTPRequest.RESULT_NO_RESPONSE,
	]:
		var retry: Response = await _request(HTTPClient.METHOD_GET, path, {}, 45.0, true)
		if retry.outcome in [Outcome.REJECTED, Outcome.UNKNOWN]:
			retry.diagnostic = "First attempt: %s; retry: %s" % [response.diagnostic, retry.diagnostic]
		return retry
	return response


func clear_journal() -> Response:
	return await _request(HTTPClient.METHOD_DELETE, "/journal")


func record_events(events: Array[Dictionary]) -> Response:
	return await _request(HTTPClient.METHOD_POST, "/journal/events", {"events": events})


func shutdown() -> Response:
	return await _request(HTTPClient.METHOD_POST, "/shutdown", {}, 45.0)


func update_status() -> Response:
	return await _request(HTTPClient.METHOD_GET, "/updates", {}, 5.0, false, true)


func check_for_update(current: String) -> Response:
	var path: String = "/updates/check?current=%s" % current.uri_encode()
	return await _request(HTTPClient.METHOD_POST, path, {}, 20.0, false, true, true)


func download_update(version: String) -> Response:
	var path: String = "/updates/download?version=" + version.uri_encode()
	return await _request(HTTPClient.METHOD_POST, path, {}, 5.0, false, true, true)


func verify_update(version: String) -> Response:
	var path: String = "/updates/verify?version=" + version.uri_encode()
	return await _request(HTTPClient.METHOD_POST, path, {}, 20.0, false, true, true)


func close() -> void:
	_closed = true
	var requests: Dictionary[Exchange, HTTPRequest] = _inflight.duplicate()
	var queued: Array[Exchange] = _writes.duplicate()
	_inflight.clear()
	_writes.clear()
	_active_write = null
	for exchange: Exchange in requests:
		var request: HTTPRequest = requests[exchange]
		request.cancel_request()
		request.queue_free()
		exchange.finished.emit(Response.new(Outcome.CANCELLED))
	for exchange: Exchange in queued:
		exchange.finished.emit(Response.new(Outcome.CANCELLED))


func open_events() -> WebSocketPeer:
	var socket: WebSocketPeer = WebSocketPeer.new()
	socket.inbound_buffer_size = MAX_RESPONSE_BYTES
	socket.max_queued_packets = 64
	socket.handshake_headers = PackedStringArray([_authorization(_connection["token"])])
	var url: String = "ws://" + String(_connection["endpoint"]).trim_prefix("http://") + "/events"
	return socket if socket.connect_to_url(url) == OK else null


func read_event(socket: WebSocketPeer) -> Variant:
	var packet: PackedByteArray = socket.get_packet()
	return _decode_json(packet) if socket.was_string_packet() else null

# --- Private ---

func _request(method: HTTPClient.Method, path: String, body: Dictionary = {}, timeout: float = 15.0, text_response: bool = false, probe: bool = false, independent: bool = false) -> Response:
	if _closed:
		return Response.new(Outcome.CANCELLED)
	if not probe:
		if not _synchronized:
			return Response.new(Outcome.NOT_SENT, "Нет связи со службой управления VPN. Дождитесь восстановления связи.")
		if _inflight.size() + _writes.size() >= MAX_PENDING:
			return Response.new(Outcome.BUSY, "Клиент управления VPN занят.")

	var exchange: Exchange = Exchange.new()
	exchange.connection = _connection
	exchange.method = method
	exchange.path = path
	exchange.payload = "" if body.is_empty() else JSON.stringify(body)
	exchange.timeout = timeout
	exchange.text_response = text_response
	if method == HTTPClient.METHOD_GET or independent:
		_dispatch(exchange)
	elif _active_write == null:
		_active_write = exchange
		_dispatch(exchange)
	else:
		_writes.append(exchange)
	return await exchange.finished


func _dispatch(exchange: Exchange) -> void:
	var request: HTTPRequest = HTTPRequest.new()
	request.timeout = exchange.timeout
	request.body_size_limit = -1 if exchange.text_response else MAX_RESPONSE_BYTES
	request.max_redirects = 0
	add_child(request)
	_inflight[exchange] = request
	request.request_completed.connect(_on_request_completed.bind(exchange))
	var headers: PackedStringArray = [_authorization(exchange.connection["token"]), "Content-Type: application/json"]
	var endpoint: String = exchange.connection["endpoint"]
	var error: Error = request.request(endpoint + exchange.path, headers, exchange.method, exchange.payload)
	if error != OK:
		exchange.start_error = error
		_on_request_completed.call_deferred(HTTPRequest.RESULT_CANT_CONNECT, 0, PackedStringArray(), PackedByteArray(), exchange)


func _advance_writes(previous_answered: bool) -> void:
	# Don't send queued mutations to a replacement backend or after an unknown outcome.
	while not _writes.is_empty():
		var exchange: Exchange = _writes.pop_front()
		if previous_answered and _synchronized and exchange.connection == _connection:
			_active_write = exchange
			_dispatch(exchange)
			return
		# Finish later so these callers cannot enqueue ahead of an older write.
		_finish_unsent.call_deferred(exchange)


func _finish_unsent(exchange: Exchange) -> void:
	if _closed:
		exchange.finished.emit(Response.new(Outcome.CANCELLED))
	else:
		exchange.finished.emit(Response.new(Outcome.NOT_SENT, "Команда не отправлена: требуется сверка состояния VPN-службы."))


func _read_response(result: int, code: int, raw: PackedByteArray, exchange: Exchange) -> Response:
	var failure: Response
	if result == HTTPRequest.RESULT_SUCCESS and exchange.connection == _connection:
		if exchange.text_response and code == 200:
			return Response.new(Outcome.OK, "", raw.get_string_from_utf8())
		var data: Variant = _decode_json(raw)
		if data is Dictionary:
			if not exchange.text_response and code in [200, 202]:
				return Response.new(Outcome.OK, "", data)
			var error_code: int = VpnError.read_code(data.get("code"), Constants.ErrorCode.REQUEST_REJECTED)
			failure = Response.new(Outcome.REJECTED, VpnPresentation.error_message(error_code), null, error_code)
			failure.diagnostic = "HTTP %d (%s)" % [code, VpnPresentation.error_identifier(error_code)]
			return failure
	failure = Response.new(Outcome.UNKNOWN, "Ответ не получен: результат команды неизвестен. Запрос не будет повторён.")
	failure.transport_result = result
	if exchange.text_response:
		if exchange.start_error != OK:
			failure.diagnostic = "HTTPRequest.request: %s (%d)" % [error_string(exchange.start_error), exchange.start_error]
		elif exchange.connection != _connection:
			failure.diagnostic = "Local VPN service changed during the request"
		else:
			var result_name: String = str(result)
			for constant: String in ClassDB.class_get_enum_constants(&"HTTPRequest", &"Result"):
				if ClassDB.class_get_integer_constant(&"HTTPRequest", constant) == result:
					result_name = constant
					break
			failure.diagnostic = "HTTPRequest: %s · HTTP %d · received %d bytes" % [result_name, code, raw.size()]
	return failure


func _authorization(token: String) -> String:
	return "Authorization: Bearer " + token


func _decode_json(bytes: PackedByteArray) -> Variant:
	var parser: JSON = JSON.new()
	return parser.data if parser.parse(bytes.get_string_from_utf8()) == OK else null
