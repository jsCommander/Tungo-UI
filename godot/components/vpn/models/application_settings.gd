class_name ApplicationSettings extends RefCounted

# --- State ---

var revision: int = 0
var theme_mode: String = "system"
var selected_profile_id: String = ""
var ui_scale: float = 1.0
var sfx_muted: bool = false
var error_telemetry_enabled: bool = false

# --- Public ---

static func valid(data: Dictionary) -> bool:
	var revision_value: Variant = data.get("revision")
	return (revision_value is int or revision_value is float) and revision_value >= 0 and int(revision_value) == revision_value \
		and data.get("theme_mode", "system") in Constants.THEME_MODES and data.get("ui_scale", 1.0) in Constants.UI_SCALES \
		and data.get("selected_profile_id", "") is String and data.get("sfx_muted", false) is bool \
		and data.get("error_telemetry_enabled", false) is bool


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


func copy() -> ApplicationSettings:
	var result: ApplicationSettings = ApplicationSettings.new()
	result.revision = revision
	result.theme_mode = theme_mode
	result.selected_profile_id = selected_profile_id
	result.ui_scale = ui_scale
	result.sfx_muted = sfx_muted
	result.error_telemetry_enabled = error_telemetry_enabled
	return result
