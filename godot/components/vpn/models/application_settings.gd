class_name ApplicationSettings extends RefCounted

# --- State ---

var revision: int = 0
var theme_mode: String = "system"
var selected_profile_id: String = ""
var ui_scale: float = 1.0
var mascot_sound: bool = false

# --- Public ---

static func from_wire(data: Dictionary) -> ApplicationSettings:
	var result: ApplicationSettings = ApplicationSettings.new()
	result.revision = int(data.get("revision", 0))
	result.theme_mode = str(data.get("theme_mode", "system"))
	result.selected_profile_id = str(data.get("selected_profile_id", ""))
	result.ui_scale = float(data.get("ui_scale", 1.0))
	result.mascot_sound = bool(data.get("mascot_sound", false))
	return result


func to_wire() -> Dictionary:
	return {"revision": revision, "theme_mode": theme_mode, "selected_profile_id": selected_profile_id, "ui_scale": ui_scale, "mascot_sound": mascot_sound}
