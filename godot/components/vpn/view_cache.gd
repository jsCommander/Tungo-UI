class_name VpnViewCache extends RefCounted

# --- State ---

var _path: String
var _signature: String = ""

# --- Lifecycle ---

func _init(path: String) -> void:
	_path = path

# --- Public ---

func read() -> VpnView:
	var config: ConfigFile = ConfigFile.new()
	if config.load(_path) != OK or config.get_value("cache", "version", 0) != 1:
		return null
	var state: Variant = config.get_value("connection", "state", null)
	var profiles: Variant = config.get_value("cache", "profiles", null)
	if not state is int or state < 0 or state >= Constants.STATES.size() or not profiles is Array:
		return null
	var view: VpnView = VpnView.new()
	for value: Variant in profiles:
		if not value is Dictionary:
			return null
		var entry: Dictionary = value
		for field: String in ["id", "name", "endpoint"]:
			if not entry.get(field) is String:
				return null
		view.profiles.append(ProfileInfo.from_wire(entry))
	view.snapshot.state = state as Constants.ConnectionState
	view.snapshot.session_id = str(config.get_value("connection", "session_id", ""))
	view.snapshot.active_profile_id = str(config.get_value("connection", "profile_id", ""))
	var error_message: String = str(config.get_value("connection", "error_message", ""))
	if not error_message.is_empty():
		view.snapshot.last_error = VpnError.from_wire({"code": str(config.get_value("connection", "error_code", "")), "message": error_message})
	view.received = true
	return view


func write(view: VpnView) -> Error:
	if not view.synchronized:
		return OK
	# Only the public metadata and last status enter the UI cache. The native
	# profile store remains the sole owner of keys and configuration contents.
	var profiles: Array[Dictionary] = []
	for profile: ProfileInfo in view.profiles:
		profiles.append({"id": profile.id, "name": profile.name, "endpoint": profile.endpoint})
	var snapshot: ConnectionSnapshot = view.snapshot
	var config: ConfigFile = ConfigFile.new()
	config.set_value("cache", "version", 1)
	config.set_value("cache", "profiles", profiles)
	config.set_value("connection", "state", int(snapshot.state))
	config.set_value("connection", "session_id", snapshot.session_id)
	config.set_value("connection", "profile_id", snapshot.active_profile_id)
	config.set_value("connection", "error_code", snapshot.last_error.code if snapshot.last_error != null else "")
	config.set_value("connection", "error_message", snapshot.last_error.message if snapshot.last_error != null else "")
	var signature: String = config.encode_to_text()
	if signature == _signature:
		return OK
	var result: Error = DirAccess.make_dir_recursive_absolute(_path.get_base_dir())
	if result != OK:
		return result
	result = config.save(_path + ".tmp")
	if result == OK:
		result = DirAccess.rename_absolute(_path + ".tmp", _path)
	if result == OK:
		_signature = signature
	return result
