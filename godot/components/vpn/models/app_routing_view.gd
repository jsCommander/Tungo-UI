class_name AppRoutingView extends RefCounted

# --- State ---

var supported: bool = false
var settings: AppRoutingSettings = AppRoutingSettings.new()
var preset: Array[RoutingApp] = []
var applied_revision: int = 0
var pending: bool = false
var error: VpnError

# --- Public ---

static func from_wire(data: Dictionary) -> AppRoutingView:
	var result: AppRoutingView = AppRoutingView.new()
	result.supported = bool(data["supported"])
	result.settings = AppRoutingSettings.from_wire(data["settings"])
	for entry: Dictionary in data["preset"]:
		result.preset.append(RoutingApp.from_wire(entry))
	result.applied_revision = int(data["applied_revision"])
	result.pending = bool(data["pending"])
	var failure: Variant = data.get("error")
	if failure is Dictionary:
		result.error = VpnError.from_wire(failure, Constants.ErrorCode.ROUTING_STORAGE)
	elif failure is String and not failure.is_empty():
		result.error = VpnError.from_wire({"code": Constants.ErrorCode.ROUTING_STORAGE})
	return result
