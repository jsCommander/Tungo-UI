class_name ReleaseUpdates extends RefCounted

# --- Constants ---

const RELEASES: String = "https://github.com/jsCommander/Tungo-UI/releases/latest"

# --- Signals ---

signal changed

# --- State ---

var phase: String = "idle"
var available_version: String = ""
var notes_ru: String = ""
var notes_en: String = ""
var size: float = 0.0
var downloaded: float = 0.0
var _target_version: String = ""
var _waiting_for_service: bool = false

var _startup_checked: bool = false
var _background: bool = false

# --- Lifecycle ---

func _init() -> void:
	SB.app_update_download_changed.connect(_on_download_changed)
	SB.app_update_install_finished.connect(_on_install_finished)
	SB.vpn_state_changed.connect(_on_vpn_state_changed)

# --- Handlers ---

func _on_vpn_state_changed(view: VpnView) -> void:
	if _waiting_for_service and view.synchronized and VpnControl.release_update_api() != null:
		open()


func _on_download_changed(state: ReleaseState) -> void:
	if phase in ["starting_download", "downloading"] and state.version == available_version:
		_accept_state(state)


func _on_install_finished(result: String) -> void:
	if phase not in ["installing", "permission_required", "installer_opened"]:
		return
	if result == "permission_granted":
		_verify_and_install()
	else:
		if result not in ["permission_required", "installer_opened"]:
			_target_version = ""
		_set_phase(result)


# --- Public ---

func install() -> void:
	if busy():
		return
	if phase in ["manual", "unavailable"]:
		if OS.shell_open(RELEASES) != OK:
			VpnControl.report_update_error(Constants.ErrorCode.UPDATE_RELEASE_OPEN_FAILED)
		return
	if available_version.is_empty():
		return
	var api: VpnApiClient = VpnControl.release_update_api()
	if api == null:
		_show_connection_error()
		return
	_target_version = available_version
	if phase in ["ready", "install_failed"]:
		_verify_and_install()
		return
	downloaded = 0.0
	_set_phase("starting_download")
	var response: VpnApiClient.Response = await api.request(HTTPClient.METHOD_POST, "/updates/download?version=" + _target_version.uri_encode(), {}, 5.0)
	# A fast download can finish before the HTTP acknowledgement arrives.
	if phase == "starting_download":
		_accept(response)


func check_at_startup(api: VpnApiClient) -> String:
	if _startup_checked or phase != "idle":
		return ""
	_startup_checked = true
	_background = true
	_set_phase("checking")
	var response: VpnApiClient.Response = await _check(api)
	if _background and (response.outcome != VpnApiClient.Outcome.OK or not response.body is Dictionary \
			or response.body.get("phase") not in ["available", "ready", "manual"]):
		_set_phase("idle")
		return ""
	_accept(response)
	return available_version if phase in ["available", "ready", "manual"] else ""


func open(user_requested: bool = false) -> void:
	_background = false
	if busy():
		return
	var api: VpnApiClient = VpnControl.release_update_api()
	_waiting_for_service = api == null
	if _waiting_for_service:
		if user_requested:
			_show_connection_error()
		else:
			_set_phase("connection_failed")
		return
	available_version = ""
	_set_phase("checking")
	_accept(await _check(api))


func busy() -> bool:
	return phase == "checking" or update_in_progress()


func update_in_progress() -> bool:
	return phase in ["starting_download", "downloading", "verifying", "installing", "permission_required", "installer_opened"]


# --- Private ---

func _check(api: VpnApiClient) -> VpnApiClient.Response:
	return await api.request(HTTPClient.METHOD_POST, "/updates/check?current=" + Constants.VERSION.uri_encode(), {}, 20.0)


func _verify_and_install() -> void:
	var api: VpnApiClient = VpnControl.release_update_api()
	if api == null:
		_show_connection_error()
		return
	_set_phase("verifying")
	_accept(await api.request(HTTPClient.METHOD_POST, "/updates/verify?version=" + _target_version.uri_encode(), {}, 20.0), true)


func _accept(response: VpnApiClient.Response, verified_for_install: bool = false) -> void:
	if response.outcome != VpnApiClient.Outcome.OK or not response.body is Dictionary:
		_show_connection_error()
		return
	var state: ReleaseState = ReleaseState.from_wire(response.body)
	if state == null:
		_show_connection_error()
		return
	if phase == "checking":
		notes_ru = state.notes_ru
		notes_en = state.notes_en
	_accept_state(state, verified_for_install)


func _accept_state(state: ReleaseState, verified_for_install: bool = false) -> void:
	var next_phase: String = state.phase
	var version: String = state.version
	if OS.has_feature("android") and next_phase in ["manual", "unavailable"]:
		_target_version = ""
		available_version = ""
		_set_phase("apk_unavailable")
		return
	if next_phase == "version_changed" or (not _target_version.is_empty() and version != _target_version):
		_target_version = ""
		available_version = ""
		_set_phase("version_changed")
		VpnControl.report_update_error(Constants.ErrorCode.UPDATE_VERSION_CHANGED, true, Constants.AlertKind.WARNING)
		return
	available_version = version
	size = state.size
	downloaded = state.downloaded
	if next_phase == "ready" and not _target_version.is_empty():
		if verified_for_install:
			var path: String = state.path
			if path.is_empty():
				_show_connection_error()
				return
			_set_phase("installing")
			SB.app_update_install_requested.emit(path, version)
		else:
			_verify_and_install()
		return
	if next_phase != "downloading":
		_target_version = ""
	_set_phase(next_phase)
	if next_phase in ["check_failed", "download_failed"]:
		var error_code: int = Constants.ErrorCode.UPDATE_DOWNLOAD_FAILED
		if next_phase == "check_failed":
			error_code = Constants.ErrorCode.UPDATE_CHECK_FAILED
		elif verified_for_install:
			error_code = Constants.ErrorCode.UPDATE_VERIFY_FAILED
		if state.error_code != Constants.ErrorCode.NONE:
			error_code = state.error_code
		VpnControl.report_update_error(error_code, false)


func _set_phase(value: String) -> void:
	phase = value
	changed.emit()


func _show_connection_error() -> void:
	_target_version = ""
	_set_phase("connection_failed")
	VpnControl.report_update_error(Constants.ErrorCode.UPDATE_CONTROL_FAILED)
