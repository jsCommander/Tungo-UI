class_name AppRoutingSettings extends RefCounted

# --- State ---

var revision: int = 1
var ru_preset: bool = true
var ip_route_preset: bool = true

# --- Public ---

static func from_wire(data: Dictionary) -> AppRoutingSettings:
	var result: AppRoutingSettings = AppRoutingSettings.new()
	result.revision = int(data["revision"])
	result.ru_preset = bool(data["ru_preset"])
	result.ip_route_preset = bool(data.get("ip_route_preset", result.ip_route_preset))
	return result


func to_wire() -> Dictionary:
	return {
		"revision": revision,
		"ru_preset": ru_preset,
		"ip_route_preset": ip_route_preset,
	}


func copy() -> AppRoutingSettings:
	var result: AppRoutingSettings = AppRoutingSettings.new()
	result.revision = revision
	result.ru_preset = ru_preset
	result.ip_route_preset = ip_route_preset
	return result
