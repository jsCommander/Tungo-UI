class_name VpnAvailability extends Resource

class Download:
	var state: String
	var received_bytes: int
	var expected_bytes: int

	func _init(data: Dictionary) -> void:
		state = data.get("state", "unavailable")
		received_bytes = data.get("received_bytes", 0)
		expected_bytes = data.get("expected_bytes", 0)

# --- State ---

var vps: Download
var youtube: Download
var discord: Download
var manual_checked_at: String
var list_status: String

# --- Public ---

static func from_wire(data: Dictionary) -> VpnAvailability:
	var result: VpnAvailability = VpnAvailability.new()
	result.vps = Download.new(data.get("vps", {}))
	result.youtube = Download.new(data.get("youtube", {}))
	result.discord = Download.new(data.get("discord", {}))
	result.manual_checked_at = data.get("manual_checked_at", "")
	result.list_status = data.get("list_status", "")
	return result
