class_name VpnAvailability extends RefCounted

class Download:
	var state: String
	var received_bytes: int
	var expected_bytes: int

	func _init(data: Dictionary) -> void:
		state = data.get("state", "unavailable")
		received_bytes = data.get("received_bytes", 0)
		expected_bytes = data.get("expected_bytes", 0)

# --- State ---

var youtube: Download
var discord: Download
var request_id: String
var list_status: String

# --- Public ---

static func from_wire(data: Dictionary) -> VpnAvailability:
	var result: VpnAvailability = VpnAvailability.new()
	result.youtube = Download.new(data.get("youtube", {}))
	result.discord = Download.new(data.get("discord", {}))
	result.request_id = data.get("request_id", "")
	result.list_status = data.get("list_status", "")
	return result
