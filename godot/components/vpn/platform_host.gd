class_name VpnPlatformHost extends RefCounted

# --- Signals ---

signal permission_result(profile_id: String, granted: bool)
signal apps_received(apps: Array[RoutingApp], message: String)
signal journal_save_finished(message: String, kind: Constants.AlertKind)

# --- State ---

var _runtime: String = ""
var _android: Object
var _executable: String = ""
var _fixture: String = ""
var _pid: int = -1
var _test_routing: bool = false

# --- Public ---

func configure(executable: String, fixture: String, test_routing: bool = false) -> void:
	assert(not test_routing or (OS.get_cmdline_user_args().has("--test-profile") and not fixture.is_empty()), "Routing fixtures require an isolated test profile")
	_executable = executable
	_fixture = fixture
	_test_routing = test_routing
	if OS.has_feature("android"):
		if Engine.has_singleton("TunGoPlatform"):
			_android = Engine.get_singleton("TunGoPlatform")
			_android.connect("vpn_permission", _on_permission_result)
			_android.connect("apps_received", _on_apps_received)
			_android.connect("logs_exported", _on_logs_exported)
			_android.call("start_backend")
		return
	_runtime = fixture.path_join("runtime") if not fixture.is_empty() else OS.get_cache_dir().path_join("TunGo/control")


func connection() -> Dictionary:
	var content: String = ""
	if _android != null:
		content = String(_android.call("get_connection"))
	elif not _runtime.is_empty():
		var file: FileAccess = FileAccess.open(_runtime.path_join("tungo-instance-lock.json"), FileAccess.READ)
		if file != null:
			content = file.get_as_text()
	if content.is_empty():
		return {}
	var data: Variant = JSON.parse_string(content)
	if data is Dictionary and data.get("endpoint") is String and data.get("token") is String:
		var endpoint: String = data["endpoint"]
		var port: String = endpoint.trim_prefix("http://127.0.0.1:")
		if endpoint.begins_with("http://127.0.0.1:") and port.is_valid_int() and str(port.to_int()) == port and port.to_int() > 0 and port.to_int() <= 65535 and String(data["token"]).length() == 64:
			return data
	return {}


func ensure_started() -> bool:
	if _android != null:
		_android.call("start_backend")
		return true
	if _pid > 0 and OS.is_process_running(_pid):
		return true
	if _executable.is_empty() or not FileAccess.file_exists(_executable):
		return false
	var tunnel: String = _executable.get_base_dir().path_join("tungo-tunnel.exe" if OS.has_feature("windows") else "tungo-tunnel")
	if OS.has_feature("linux") and not OS.has_feature("android") and FileAccess.file_exists("/usr/local/lib/tungo/tungo-tunnel"):
		tunnel = "/usr/local/lib/tungo/tungo-tunnel"
	var arguments: PackedStringArray = ["--runtime", _runtime, "--tunnel", tunnel]
	if not _fixture.is_empty():
		arguments.append_array(["--test-profile", "--data", _fixture.path_join("data")])
		if _test_routing:
			arguments.append("--test-app-routing")
	_pid = OS.create_process(_executable, arguments, false)
	return _pid > 0


func prepare_connect(profile_id: String) -> bool:
	if _android == null:
		return true
	return bool(_android.call("prepare_connect", profile_id))


func display_scale() -> float:
	if _android != null:
		return float(_android.call("get_density"))
	if OS.has_feature("macos") and DisplayServer.get_name() != "headless":
		# Godot's macOS window coordinates use the maximum screen backing scale.
		return DisplayServer.screen_get_max_scale()
	return 1.0


func request_apps() -> void:
	if _android != null:
		_android.call("request_apps")
	else:
		apps_received.emit([], "Выбор приложений доступен только на Android.")


func save_journal(content: String, filename: String) -> void:
	if _android != null:
		# Keep the native plugin method name at the Android boundary.
		_android.call("export_logs", content, filename)
	else:
		journal_save_finished.emit("Системное сохранение журнала недоступно.", Constants.AlertKind.ERROR)


func close() -> void:
	if _android != null:
		_android.call("detach_ui")
		_android.disconnect("vpn_permission", _on_permission_result)
		_android.disconnect("apps_received", _on_apps_received)
		_android.disconnect("logs_exported", _on_logs_exported)
		_android = null

# --- Handlers ---

func _on_logs_exported(code: int, success: bool) -> void:
	var message: String = ""
	if success:
		message = tr("Логи сохранены.")
	elif code != Constants.ErrorCode.NONE:
		message = VpnPresentation.error_message(code)
	journal_save_finished.emit(message, Constants.AlertKind.SUCCESS if success else Constants.AlertKind.ERROR)


func _on_permission_result(profile_id: String, granted: bool) -> void:
	permission_result.emit(profile_id, granted)


func _on_apps_received(payload: String) -> void:
	var data: Variant = JSON.parse_string(payload)
	var apps: Array[RoutingApp] = []
	if not data is Dictionary or not data.get("apps") is Array:
		apps_received.emit(apps, VpnPresentation.error_message(Constants.ErrorCode.ROUTING_APPS))
		return
	for entry: Dictionary in data["apps"]:
		apps.append(RoutingApp.from_wire(entry, true))
	apps.sort_custom(func(left: RoutingApp, right: RoutingApp) -> bool: return left.name.naturalnocasecmp_to(right.name) < 0)
	var failure: Variant = data.get("error")
	apps_received.emit(apps, VpnPresentation.error_message(VpnError.read_code(failure.get("code"), Constants.ErrorCode.ROUTING_APPS)) if failure is Dictionary else "")
