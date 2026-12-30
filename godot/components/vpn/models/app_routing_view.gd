class_name AppRoutingView extends RefCounted

# --- State ---

var supported: bool = false
var settings: AppRoutingSettings = AppRoutingSettings.new()
var error: VpnError

# --- Public ---

static func from_wire(data: Dictionary) -> AppRoutingView:
	var result: AppRoutingView = AppRoutingView.new()
	result.supported = bool(data["supported"])
	result.settings = AppRoutingSettings.from_wire(data["settings"])
	var failure: Variant = data.get("error")
	if failure is Dictionary:
		result.error = VpnError.from_wire(failure, Constants.ErrorCode.ROUTING_STORAGE)
	return result
