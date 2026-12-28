class_name VpnView extends Resource

# --- Exports ---

@export var profiles: Array[ProfileInfo] = []
@export var snapshot: ConnectionSnapshot = ConnectionSnapshot.new()
@export var received: bool = false
@export var synchronized: bool = false
@export var sync_message: String = ""
@export var sync_error_code: int

# --- State ---

var routing: AppRoutingView = AppRoutingView.new()
var settings: ApplicationSettings = ApplicationSettings.new()
var instance_id: String = ""
var journal_revision: int = 0
var journal_reset: int = 0
var journal_error: VpnError
var reports_pending: int = -1
var reports_delivered: int = -1

# --- Public ---

func is_checking_status() -> bool:
	return not synchronized and sync_message.is_empty()


func can_connect_profile(id: String) -> bool:
	for item: ProfileInfo in profiles:
		if item.id == id:
			return not item.invalid and not id.is_empty()
	return false


func available_profiles() -> Array[ProfileInfo]:
	return profiles.filter(func(item: ProfileInfo) -> bool: return not item.invalid)


func active_profile_id() -> String:
	return snapshot.active_profile_id if synchronized and snapshot.is_active() else ""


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
	result.settings = ApplicationSettings.from_wire(data.get("settings", {}))
	result.journal_revision = int(data.get("journal_revision", 0))
	result.journal_reset = int(data.get("journal_reset", 0))
	var reports: Variant = data.get("reports")
	if reports is Dictionary:
		result.reports_pending = int(reports.get("pending", -1))
		result.reports_delivered = int(reports.get("delivered", -1))
	var failure: Variant = data.get("journal_error")
	if failure is Dictionary:
		result.journal_error = VpnError.from_wire(failure, Constants.ErrorCode.JOURNAL_STORAGE)
	elif failure is String and not failure.is_empty():
		result.journal_error = VpnError.from_wire({"code": Constants.ErrorCode.JOURNAL_STORAGE})
	return result
