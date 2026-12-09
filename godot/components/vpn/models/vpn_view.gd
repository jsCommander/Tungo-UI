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
var settings: ApplicationSettings = ApplicationSettings.new()
var log_revision: int = 0
var journal_error: String = ""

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
	for entry: Dictionary in data.get("logs", []):
		result.logs.append(VpnLogEntry.from_wire(entry))
	result.settings = ApplicationSettings.from_wire(data.get("settings", {}))
	result.log_revision = int(data.get("log_revision", 0))
	result.journal_error = str(data.get("journal_error", ""))
	return result
