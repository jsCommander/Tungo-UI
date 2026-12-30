class_name Log extends RefCounted

# --- Constants ---

# Configuration stays outside the script: Godot 4.7 retains scripts
# with static variables even with @static_unload, leaking them at exit.
const DEBUG_SETTING: StringName = &"debug/logs/enabled"

# --- Public ---

static func get_log_message(type: String, component_name: String, message: String) -> String:
	return format_line(get_timestamp(), type, component_name, message + " · source=godot." + component_name.to_snake_case())

static func format_line(timestamp: String, level: String, subsystem: String, message: String) -> String:
	var component: String = subsystem.replace("\r\n", " ").replace("\r", " ").replace("\n", " ")
	var text: String = message.replace("\r\n", " ").replace("\r", " ").replace("\n", " ")
	return "[%s] [%s] [%s] %s" % [timestamp, level, component, text]

static func log_debug(component_name: String, message: String) -> void:
	if not is_debug_enabled():
		return
	var log_message: String = get_log_message("DEBUG", component_name, message)
	print(log_message)

static func log_info(component_name: String, message: String) -> void:
	var log_message: String = get_log_message("INFO", component_name, message)
	print(log_message)

static func log_warn(component_name: String, message: String) -> void:
	var log_message: String = get_log_message("WARN", component_name, message)
	print(log_message)
	push_warning(log_message)

static func log_error(component_name: String, message: String) -> void:
	var log_message: String = get_log_message("ERROR", component_name, message)
	print(log_message)
	push_error(log_message)

static func get_timestamp() -> String:
	return Time.get_datetime_string_from_system(true) + "Z"


static func is_debug_enabled() -> bool:
	return bool(ProjectSettings.get_setting(DEBUG_SETTING, true))


static func set_debug_enabled(enabled: bool) -> void:
	# In-memory only; do not write project.godot or user settings.
	ProjectSettings.set_setting(DEBUG_SETTING, enabled)
