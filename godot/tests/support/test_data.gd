extends RefCounted

# --- State ---

var _data: Dictionary = {}

# --- Public ---

func profile(overrides: Dictionary = {}) -> void:
	_data.get_or_add("profiles", []).append(overrides)


func import_file(overrides: Dictionary = {}) -> int:
	var files: Array = _data.get_or_add("imports", [])
	files.append(overrides)
	return files.size() - 1


func legacy_profile(name: String = "Old profile") -> void:
	_data.legacy = name


func log_entry(overrides: Dictionary = {}) -> void:
	_data.get_or_add("logs", []).append(overrides)


func session(overrides: Dictionary = {}) -> void:
	_data.get_or_add("sessions", []).append(overrides)


func settings(overrides: Dictionary = {}) -> void:
	_data.settings = overrides


func routing(overrides: Dictionary = {}) -> void:
	_data.routing = overrides


func prepare(directory: String, tree: SceneTree) -> bool:
	if _data.is_empty():
		return true
	var file: FileAccess = FileAccess.open(directory.path_join("seed.json"), FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(_data))
	file.close()
	var executable: String = "go"
	var args: PackedStringArray = ["run", ProjectSettings.globalize_path("res://../vpn-backend/testdata/seed/main.go"), directory]
	for argument: String in OS.get_cmdline_user_args():
		if argument.begins_with("--fixture-seed="):
			executable = ProjectSettings.globalize_path(argument.trim_prefix("--fixture-seed="))
			args = [directory]
	var pid: int = OS.create_process(executable, args)
	if pid <= 0:
		return false
	var deadline: int = Time.get_ticks_msec() + 20000
	while OS.is_process_running(pid):
		if Time.get_ticks_msec() >= deadline:
			OS.kill(pid)
			return false
		await tree.process_frame
	return OS.get_process_exit_code(pid) == 0
