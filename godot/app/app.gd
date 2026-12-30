class_name TunGoApp extends Node2D

# --- Constants ---

const QUIT_GRACE_SECONDS: float = 5.0

# --- @onready ---

@onready var tray: DesktopTray = %Tray

# --- State ---

var _quitting: bool = false
var _old_auto_quit: bool = true
var _in_tray: bool = false
var _last_state: String = "disconnected"
var _last_sync_message: String = ""
var _update_installer: String = ""
var _android_update_host: Object

# --- Lifecycle ---

func _ready() -> void:
	if OS.has_feature("macos") and get_parent() == get_tree().root:
		var display_scale: float = VpnControl.display_scale()
		if display_scale > 1.0:
			var window: Window = get_window()
			var width: int = int(ProjectSettings.get_setting("display/window/size/window_width_override"))
			var height: int = int(ProjectSettings.get_setting("display/window/size/window_height_override"))
			var usable: Vector2i = DisplayServer.screen_get_usable_rect(window.current_screen).size
			window.size = Vector2i(Vector2(width, height) * display_scale).min(Vector2i(Vector2(usable) * 0.9))
			window.move_to_center()
	SB.vpn_state_changed.connect(_on_vpn_state_changed)
	SB.connection_changed.connect(_on_vpn_state_changed)
	SB.profiles_changed.connect(_on_vpn_state_changed)
	SD.selected_profile_changed.connect(_on_selected_profile_changed)
	SB.operation_finished.connect(_on_operation_finished)
	SB.vpn_stopped.connect(_on_stopped)
	SB.vpn_shutdown_failed.connect(_on_shutdown_failed)
	SB.app_close_requested.connect(_on_close_requested)
	SB.app_quit_requested.connect(quit_application)
	SB.app_update_install_requested.connect(_on_update_install_requested)
	if OS.has_feature("android") and Engine.has_singleton("TunGoPlatform"):
		var host: Object = Engine.get_singleton("TunGoPlatform")
		# Object.has_method does not look up methods registered by an Android plugin.
		if bool(host.call("has_java_method", "install_update")) and host.has_signal("update_install_result"):
			_android_update_host = host
			host.connect("update_install_result", _on_android_update_install_result)
	_old_auto_quit = get_tree().auto_accept_quit
	get_tree().auto_accept_quit = false
	get_window().close_requested.connect(_on_close_requested)
	tray.action_requested.connect(_on_tray_action)
	tray.availability_changed.connect(_on_tray_availability_changed)
	_on_vpn_state_changed(VpnControl.view)
	SB.journal_ui_event.emit("app_opened", "APP", "Interface opened")


func _exit_tree() -> void:
	get_tree().auto_accept_quit = _old_auto_quit


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_IN and is_node_ready() and not _quitting:
		if OS.has_feature("windows"):
			if _in_tray and get_window().mode != Window.MODE_MINIMIZED:
				_in_tray = false
				SB.journal_ui_event.emit("window_restored", "APP", "Window restored by Windows")
			return
		if _in_tray:
			_show_window("focus")
		elif get_window().mode == Window.MODE_MINIMIZED:
			get_window().mode = Window.MODE_WINDOWED

# --- Handlers ---

func _on_selected_profile_changed() -> void:
	_on_vpn_state_changed(VpnControl.view)


func _on_vpn_state_changed(view: VpnView) -> void:
	tray.present(view, VpnPresentation.status(view))
	if _in_tray and ((view.snapshot.state == "error" and _last_state != view.snapshot.state)
		or (not view.sync_message.is_empty() and view.sync_message != _last_sync_message)):
		_show_window("vpn")
	_last_state = view.snapshot.state
	_last_sync_message = view.sync_message


func _on_operation_finished(message: String, _error_code: int, _connection_command: bool) -> void:
	if _in_tray and not message.is_empty():
		_show_window("operation")


func _on_close_requested() -> void:
	if _quitting:
		return
	if OS.has_feature("windows"):
		tray.check_windows_icon()
	if OS.has_feature("android"):
		SB.vpn_detach_requested.emit()
		get_tree().quit()
	# Godot forwards macOS application quit and window close as the same event.
	elif (tray.available or OS.has_feature("windows")) and not OS.has_feature("macos"):
		_in_tray = true
		tray.hide_window(get_window())
		if OS.has_feature("windows"):
			SB.journal_ui_event.emit("window_minimized", "APP", "Close requested; minimized to taskbar")
	else:
		quit_application()


func _on_tray_action(id: int) -> void:
	match id:
		0:
			_show_window("tray")
		1:
			var view: VpnView = VpnControl.view
			if _quitting or not view.synchronized or view.snapshot.state == "disconnecting":
				return
			if view.snapshot.is_active():
				SB.disconnection_requested.emit()
			elif view.can_connect_profile(SD.selected_profile_id):
				SB.connection_requested.emit(SD.selected_profile_id)
		2:
			quit_application()


func _on_tray_availability_changed(available: bool) -> void:
	if not available and _in_tray and not OS.has_feature("windows"):
		_show_window("unavailable")
		SB.app_notice_requested.emit("Системный трей недоступен. Окно TunGo восстановлено.", Constants.AlertKind.INFO)


func _on_stopped() -> void:
	if not _update_installer.is_empty():
		var path: String = _update_installer
		_update_installer = ""
		var started: bool = _launch_update(path)
		if started:
			get_tree().quit()
		else:
			_report_update_install_failure(Constants.ErrorCode.UPDATE_INSTALL_LAUNCH_FAILED)
		return
	if _quitting:
		get_tree().quit()

func _on_shutdown_failed() -> void:
	if not _update_installer.is_empty():
		_update_installer = ""
		_report_update_install_failure(Constants.ErrorCode.UPDATE_INSTALL_SHUTDOWN_FAILED)
		return
	_on_stopped()


func _on_update_install_requested(path: String, version: String) -> void:
	if OS.get_cmdline_user_args().has("--test-profile"):
		_report_update_install_failure(Constants.ErrorCode.UPDATE_INSTALL_UNAVAILABLE)
		return
	if OS.has_feature("android"):
		if _android_update_host != null:
			_android_update_host.call("install_update", path, version)
		else:
			_report_update_install_failure(Constants.ErrorCode.UPDATE_INSTALL_UNAVAILABLE)
		return
	if not FileAccess.file_exists(path):
		_report_update_install_failure(Constants.ErrorCode.UPDATE_INSTALL_FILE_MISSING)
		return
	if _quitting or not _update_installer.is_empty() or not VpnControl.view.synchronized:
		_report_update_install_failure(Constants.ErrorCode.UPDATE_INSTALL_UNAVAILABLE)
		return
	_update_installer = path
	SB.vpn_shutdown_requested.emit()


func _on_android_update_install_result(result: String, error_code: int, detail: String) -> void:
	if error_code != Constants.ErrorCode.NONE:
		_report_update_install_failure(error_code, detail)
		return
	match result:
		"started":
			SB.journal_ui_event.emit("update_install_started", "UPDATE", "Opened the Android package installer")
			SB.app_update_install_finished.emit("installer_opened")
		"installer_closed":
			SB.journal_ui_event.emit("update_install_closed", "UPDATE", "Android package installer closed")
			SB.app_update_install_finished.emit("ready")
		"permission_requested":
			SB.journal_ui_event.emit("update_install_permission_requested", "UPDATE", "Opened Android settings to allow installation")
			SB.app_update_install_finished.emit("permission_required")
		"permission_granted":
			SB.app_update_install_finished.emit("permission_granted")
		_:
			_report_update_install_failure(Constants.ErrorCode.UPDATE_INSTALL_UNAVAILABLE)

# --- Public ---

func quit_application() -> void:
	if _quitting or not _update_installer.is_empty():
		return
	_quitting = true
	SB.app_notice_requested.emit("Отключаем VPN…", Constants.AlertKind.INFO)
	get_tree().create_timer(QUIT_GRACE_SECONDS).timeout.connect(_on_stopped)
	SB.vpn_exit_requested.emit()

# --- Private ---

func _launch_update(path: String) -> bool:
	if OS.has_feature("linux"):
		return OS.create_process("/bin/sh", [path]) > 0
	if OS.has_feature("macos"):
		var directory: String = path.get_base_dir().path_join("setup-" + Crypto.new().generate_random_bytes(16).hex_encode())
		if DirAccess.make_dir_absolute(directory) != OK:
			return false
		if OS.execute("/usr/bin/ditto", ["-x", "-k", path, directory]) != 0:
			return false
		var setup: String = directory.path_join("TunGo Setup.app")
		if OS.execute("/usr/bin/codesign", ["--verify", "--deep", "--strict", setup]) != 0:
			return false
		return OS.execute("/usr/bin/open", [setup]) == 0
	return OS.shell_open(path) == OK

func _report_update_install_failure(error_code: int, detail: String = "") -> void:
	var manual: bool = error_code in [
		Constants.ErrorCode.UPDATE_INSTALL_UNAVAILABLE, Constants.ErrorCode.UPDATE_INSTALL_LAUNCH_FAILED,
		Constants.ErrorCode.UPDATE_INSTALL_INVALID_LOCATION, Constants.ErrorCode.UPDATE_INSTALL_APK_UNREADABLE,
		Constants.ErrorCode.UPDATE_INSTALL_WRONG_PACKAGE, Constants.ErrorCode.UPDATE_INSTALL_WRONG_VERSION,
		Constants.ErrorCode.UPDATE_INSTALL_APK_CHECK_FAILED, Constants.ErrorCode.UPDATE_INSTALL_URI_FAILED,
		Constants.ErrorCode.UPDATE_INSTALLER_MISSING,
	]
	SB.app_update_install_finished.emit("manual" if manual else "install_failed")
	VpnControl.report_update_error(error_code, true, Constants.AlertKind.ERROR, detail)


func _show_window(reason: String) -> void:
	_in_tray = false
	tray.restore_window(get_window())
	if OS.has_feature("windows"):
		SB.journal_ui_event.emit("window_show_" + reason, "APP", "Window restore requested: " + reason)
