class_name VpnView extends RefCounted

# --- State ---

var profiles: Array[ProfileInfo] = []
var snapshot: ConnectionSnapshot = ConnectionSnapshot.new()
var sync_message: String = ""
var sync_error_code: int
var stage: String = "initializing"
var received: bool:
	get:
		return not instance_id.is_empty()
var synchronized: bool:
	get:
		return received and stage.is_empty() and snapshot.is_known()
var routing: AppRoutingView = AppRoutingView.new()
var settings: ApplicationSettings = ApplicationSettings.new()
var instance_id: String = ""
var journal_revision: int = 0
var journal_reset: int = 0
var journal_error: VpnError
var reports_pending: int = -1
var reports_delivered: int = -1

# --- Public ---

func confirm_settings(data: Dictionary) -> bool:
	if data.revision <= settings.revision:
		return false
	settings = ApplicationSettings.from_wire(data)
	return true


func is_checking_status() -> bool:
	return not stage.is_empty() and sync_message.is_empty()


func can_connect_profile(id: String) -> bool:
	for item: ProfileInfo in profiles:
		if item.id == id:
			return not item.invalid and not id.is_empty()
	return false


func available_profiles() -> Array[ProfileInfo]:
	return profiles.filter(func(item: ProfileInfo) -> bool: return not item.invalid)


func active_profile_id() -> String:
	return snapshot.active_profile_id if synchronized and snapshot.is_active() else ""
