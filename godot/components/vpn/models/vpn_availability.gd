class_name VpnAvailability extends Resource

class Endpoint:
	var state: String
	var latency_ms: int

	func _init(data: Dictionary) -> void:
		state = data["state"]
		latency_ms = data["latency_ms"]


# --- State ---

var youtube: Endpoint
var discord: Endpoint
var attempts: int
var timeouts: int

# --- Public ---

static func from_wire(data: Dictionary) -> VpnAvailability:
	var result: VpnAvailability = VpnAvailability.new()
	result.youtube = Endpoint.new(data["youtube"])
	result.discord = Endpoint.new(data["discord"])
	result.attempts = data.get("endpoint_attempts", 0)
	result.timeouts = data.get("endpoint_timeouts", 0)
	return result
