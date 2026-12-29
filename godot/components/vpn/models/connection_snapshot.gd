class_name ConnectionSnapshot extends Resource

# --- Exports ---

@export var state: Constants.ConnectionState = Constants.ConnectionState.DISCONNECTED
@export var session_id: String = ""
@export var active_profile_id: String = ""
@export var tunnel_addresses: Array[String] = []
@export var stats: ConnectionStats = ConnectionStats.new()
@export var last_error: VpnError

# --- State ---

var availability: VpnAvailability

# --- Public ---

static func from_wire(data: Dictionary) -> ConnectionSnapshot:
	var result: ConnectionSnapshot = ConnectionSnapshot.new()
	result.state = Constants.STATES.find(data["state"]) as Constants.ConnectionState
	result.session_id = data["session_id"]
	result.active_profile_id = data["active_profile_id"]
	result.tunnel_addresses.assign(data["tunnel_addresses"])
	result.stats = ConnectionStats.from_wire(data["stats"])
	if data["last_error"] != null:
		result.last_error = VpnError.from_wire(data["last_error"], Constants.ErrorCode.CONNECTION_UNKNOWN)
	if data.has("availability"):
		result.availability = VpnAvailability.from_wire(data["availability"])
	return result


func is_active() -> bool:
	return state in [Constants.ConnectionState.CONNECTING, Constants.ConnectionState.CONNECTED,
		Constants.ConnectionState.RECONNECTING, Constants.ConnectionState.DISCONNECTING, Constants.ConnectionState.RESTARTING,
		Constants.ConnectionState.WAITING_FOR_NETWORK, Constants.ConnectionState.WAITING_FOR_DEVICE_WAKE_UP]
