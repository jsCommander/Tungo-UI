class_name VpnPlatformHost extends RefCounted

# --- Constants ---

const BackendConnection = preload("res://components/vpn/backend_connection.gd")

# --- Signals ---

signal permission_result(request_id: int, granted: bool)
signal journal_save_finished(message: String, kind: Constants.AlertKind, diagnostic: String, detail: String)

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
			_android.connect("logs_exported", _on_logs_exported)
			_android.call("start_backend")
		return
	_runtime = fixture.path_join("runtime") if not fixture.is_empty() else BackendConnection.runtime_dir()


func connection() -> Dictionary:
	if _android != null:
		return BackendConnection.parse(String(_android.call("get_connection")))
	return BackendConnection.read_runtime(_runtime) if not _runtime.is_empty() else {}


func ensure_started() -> bool:
	if _android != null:
		_android.call("start_backend")
		return true
	if _pid > 0 and OS.is_process_running(_pid):
		return true
	if _executable.is_empty() or not FileAccess.file_exists(_executable):
		return false
	var arguments: PackedStringArray = ["--runtime", _runtime]
	if not _fixture.is_empty():
		arguments.append_array(["--test-profile", "--data", _fixture.path_join("data")])
		if _test_routing:
			arguments.append("--test-app-routing")
	_pid = OS.create_process(_executable, arguments, false)
	return _pid > 0


func prepare_connect(request_id: int) -> bool:
	if _android == null:
		return true
	return bool(_android.call("prepare_connect", request_id))


func cancel_connect_permission(request_id: int) -> void:
	if _android != null:
		_android.call("cancel_connect_permission", request_id)


func display_scale() -> float:
	if _android != null:
		return float(_android.call("get_density"))
	if OS.has_feature("macos") and DisplayServer.get_name() != "headless":
		# Godot's macOS window coordinates use the maximum screen backing scale.
		return DisplayServer.screen_get_max_scale()
	return 1.0


func save_journal(content: String, filename: String) -> void:
	if _android != null:
		# Keep the native plugin method name at the Android boundary.
		_android.call("export_logs", content, filename)
	else:
		journal_save_finished.emit("Системное сохранение журнала недоступно.", Constants.AlertKind.ERROR, "journal_export_picker_failed", "Android plugin is unavailable")


func close() -> void:
	if _android != null:
		_android.call("detach_ui")
		_android.disconnect("vpn_permission", _on_permission_result)
		_android.disconnect("logs_exported", _on_logs_exported)
		_android = null

# --- Handlers ---

func _on_logs_exported(code: int, success: bool, diagnostic: String, detail: String) -> void:
	var message: String = ""
	if success:
		message = tr("Логи сохранены.")
	elif code != Constants.ErrorCode.NONE:
		message = VpnPresentation.error_message(code)
	journal_save_finished.emit(message, Constants.AlertKind.SUCCESS if success else Constants.AlertKind.ERROR, diagnostic, detail)


func _on_permission_result(request_id: int, granted: bool) -> void:
	permission_result.emit(request_id, granted)
