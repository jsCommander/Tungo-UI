class_name VpnView extends Resource

# --- Exports ---

@export var profiles: Array[ProfileInfo] = []
@export var snapshot: ConnectionSnapshot = ConnectionSnapshot.new()
@export var received: bool = false
@export var synchronized: bool = false
@export var sync_message: String = ""

# --- State ---

var logs: Array[VpnLogEntry] = []
var routing: AppRoutingView = AppRoutingView.new()

# --- Public ---

static func from_wire(data: Dictionary) -> VpnView:
	var result: VpnView = VpnView.new()
	result.received = true
	result.synchronized = true
	result.sync_message = ""
	for entry: Dictionary in data["profiles"]:
		result.profiles.append(ProfileInfo.from_wire(entry))
	result.snapshot = ConnectionSnapshot.from_wire(data["snapshot"])
	if data.has("routing"):
		result.routing = AppRoutingView.from_wire(data["routing"])
	for entry: Dictionary in data["logs"]:
		result.logs.append(VpnLogEntry.from_wire(entry))
	return result
