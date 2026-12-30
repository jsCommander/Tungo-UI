class_name VpnApiClient extends Node

# --- Enums ---

enum Outcome { OK, REJECTED, NOT_SENT, BUSY, UNKNOWN, CANCELLED }

# --- Constants ---

const MAX_PENDING: int = 32
const MAX_RESPONSE_BYTES: int = 8 * 1024 * 1024

# --- Signals ---

signal outcome_unknown

class Response extends RefCounted:
	var outcome: Outcome
	var body: Variant
	var error_code: int
	var transport_result: int = HTTPRequest.RESULT_SUCCESS
	var diagnostic: String = ""

	func _init(result: Outcome, data: Variant = null, code: int = Constants.ErrorCode.NONE) -> void:
		outcome = result
		body = data
		match result:
			Outcome.UNKNOWN:
				error_code = Constants.ErrorCode.OUTCOME_UNKNOWN
			Outcome.NOT_SENT:
				error_code = Constants.ErrorCode.CONTROL_UNAVAILABLE
			Outcome.BUSY:
				error_code = Constants.ErrorCode.COMMAND_BUSY
			_:
				error_code = code


class Exchange extends RefCounted:
	signal finished(response: Response)

	var connection: Dictionary
	var method: HTTPClient.Method
	var text_response: bool
	var start_error: Error = OK

# --- State ---

var _connection: Dictionary = {}
var _closed: bool = false
var _inflight: Dictionary[Exchange, HTTPRequest] = {}

# --- Handlers ---

func _on_request_completed(result: int, code: int, _headers: PackedStringArray, raw: PackedByteArray, exchange: Exchange) -> void:
	if not _inflight.has(exchange):
		return
	var http: HTTPRequest = _inflight[exchange]
	_inflight.erase(exchange)
	http.queue_free()

	var response: Response = _read_response(result, code, raw, exchange)
	if response.outcome == Outcome.UNKNOWN and exchange.method != HTTPClient.METHOD_GET and exchange.connection == _connection:
		outcome_unknown.emit()
	exchange.finished.emit(response)

# --- Public ---

func set_connection(connection: Dictionary) -> void:
	_connection = connection


func close() -> void:
	_closed = true
	var requests: Dictionary[Exchange, HTTPRequest] = _inflight.duplicate()
	_inflight.clear()
	for exchange: Exchange in requests:
		var http: HTTPRequest = requests[exchange]
		http.cancel_request()
		http.queue_free()
		exchange.finished.emit(Response.new(Outcome.CANCELLED))


func request(method: HTTPClient.Method, path: String, body: Dictionary = {}, timeout: float = 15.0, text_response: bool = false) -> Response:
	if _closed:
		return Response.new(Outcome.CANCELLED)
	if _connection.is_empty():
		return Response.new(Outcome.NOT_SENT)
	if _inflight.size() >= MAX_PENDING:
		return Response.new(Outcome.BUSY)

	var exchange: Exchange = Exchange.new()
	exchange.connection = _connection
	exchange.method = method
	exchange.text_response = text_response
	var payload: String = "" if body.is_empty() else JSON.stringify(body)
	var http: HTTPRequest = HTTPRequest.new()
	http.timeout = timeout
	http.body_size_limit = -1 if exchange.text_response else MAX_RESPONSE_BYTES
	http.max_redirects = 0
	add_child(http)
	_inflight[exchange] = http
	http.request_completed.connect(_on_request_completed.bind(exchange))
	var headers: PackedStringArray = [_authorization(exchange.connection["token"]), "Content-Type: application/json"]
	var endpoint: String = exchange.connection["endpoint"]
	var error: Error = http.request(endpoint + path, headers, method, payload)
	if error != OK:
		exchange.start_error = error
		_on_request_completed.call_deferred(HTTPRequest.RESULT_CANT_CONNECT, 0, PackedStringArray(), PackedByteArray(), exchange)
	return await exchange.finished

# --- Private ---

func _read_response(result: int, code: int, raw: PackedByteArray, exchange: Exchange) -> Response:
	var failure: Response
	if result == HTTPRequest.RESULT_SUCCESS and exchange.connection == _connection:
		if exchange.text_response and code == 200:
			return Response.new(Outcome.OK, raw.get_string_from_utf8())
		var data: Variant = _decode_json(raw)
		if data is Dictionary:
			if not exchange.text_response and code in [200, 202]:
				return Response.new(Outcome.OK, data)
			var error_code: int = VpnError.read_code(data.get("code"), Constants.ErrorCode.REQUEST_REJECTED)
			failure = Response.new(Outcome.REJECTED, null, error_code)
			failure.diagnostic = "HTTP %d (code=%d)" % [code, error_code]
			return failure
	failure = Response.new(Outcome.UNKNOWN)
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
