class_name ApplicationSettings extends RefCounted

# --- State ---

var revision: int = 0
var theme_mode: String = "system"
var selected_profile_id: String = ""
var ui_scale: float = 1.0
var sfx_muted: bool = false
var error_telemetry_enabled: bool = false

# --- Public ---

static func from_wire(data: Dictionary) -> ApplicationSettings:
	var result: ApplicationSettings = ApplicationSettings.new()
	result.revision = int(data.get("revision", 0))
	result.theme_mode = str(data.get("theme_mode", "system"))
	result.selected_profile_id = str(data.get("selected_profile_id", ""))
	result.ui_scale = float(data.get("ui_scale", 1.0))
	result.sfx_muted = bool(data.get("sfx_muted", false))
	result.error_telemetry_enabled = bool(data.get("error_telemetry_enabled", false))
	return result


func to_wire() -> Dictionary:
	var data: Dictionary = {"revision": revision, "theme_mode": theme_mode, "selected_profile_id": selected_profile_id, "ui_scale": ui_scale, "sfx_muted": sfx_muted}
	data["error_telemetry_enabled"] = error_telemetry_enabled
	return data
