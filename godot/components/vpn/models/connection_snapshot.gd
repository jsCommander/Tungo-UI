class_name ConnectionSnapshot extends RefCounted

# --- State ---

var state: String = "disconnected"
var session_id: String = ""
var active_profile_id: String = ""
var stats: ConnectionStats = ConnectionStats.new()
var last_error: VpnError
var availability: VpnAvailability

# --- Public ---

static func from_wire(data: Dictionary) -> ConnectionSnapshot:
	var result: ConnectionSnapshot = ConnectionSnapshot.new()
	result.state = data["state"]
	result.session_id = data["session_id"]
	result.active_profile_id = data["active_profile_id"]
	result.stats = ConnectionStats.from_wire(data["stats"])
	if data.get("last_error") != null:
		result.last_error = VpnError.from_wire(data["last_error"], Constants.ErrorCode.CONNECTION_UNKNOWN)
	if data.has("availability"):
		result.availability = VpnAvailability.from_wire(data["availability"])
	return result


func is_active() -> bool:
	return state in ["connecting", "connected",
		"reconnecting", "disconnecting", "restarting",
		"waiting_for_network", "waiting_for_device_wake_up"]


func is_known() -> bool:
	return state in ["disconnected", "error"] or is_active()
