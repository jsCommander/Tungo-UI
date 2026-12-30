extends RefCounted

# --- Public ---

static func runtime_dir() -> String:
	return OS.get_cache_dir().path_join("TunGo/control")


static func open_events(connection: Dictionary) -> WebSocketPeer:
	var socket: WebSocketPeer = WebSocketPeer.new()
	socket.inbound_buffer_size = 8 * 1024 * 1024
	socket.max_queued_packets = 64
	socket.handshake_headers = PackedStringArray(["Authorization: Bearer " + connection["token"]])
	var url: String = "ws://" + String(connection["endpoint"]).trim_prefix("http://") + "/events"
	return socket if socket.connect_to_url(url) == OK else null


static func read_event(socket: WebSocketPeer) -> Dictionary:
	var packet: PackedByteArray = socket.get_packet()
	var parser: JSON = JSON.new()
	if socket.was_string_packet() and parser.parse(packet.get_string_from_utf8()) == OK and parser.data is Dictionary:
		return parser.data
	return {}


static func read_runtime(runtime: String) -> Dictionary:
	var file: FileAccess = FileAccess.open(runtime.path_join("tungo-instance-lock.json"), FileAccess.READ)
	return parse(file.get_as_text()) if file != null else {}


static func parse(content: String) -> Dictionary:
	if content.is_empty():
		return {}
	var data: Variant = JSON.parse_string(content)
	if data is Dictionary and data.get("endpoint") is String and data.get("token") is String:
		var endpoint: String = data["endpoint"]
		var port: String = endpoint.trim_prefix("http://127.0.0.1:")
		if endpoint.begins_with("http://127.0.0.1:") and port.is_valid_int() and str(port.to_int()) == port and port.to_int() > 0 and port.to_int() <= 65535 and String(data["token"]).length() == 64 and String(data["token"]).is_valid_hex_number(false):
			return data
	return {}
