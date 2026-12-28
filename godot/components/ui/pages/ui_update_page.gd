class_name UpdatePage extends KitSection

# --- Constants ---

const RELEASES: String = "https://github.com/jsCommander/Tungo-UI/releases/latest"
const BYTES_PER_MB: float = 1_000_000.0

# --- Signals ---

signal install_requested(path: String, version: String)

# --- @onready ---

@onready var version_label: Label = %Version
@onready var status: Label = %Status
@onready var install_hint: Label = %InstallHint
@onready var notes_section: VBoxContainer = %NotesSection
@onready var notes_panel: KitScrollPanel = %NotesPanel
@onready var notes: Label = %Notes
@onready var progress: KitProgressBar = %Progress
@onready var check: Button = %Check
@onready var install: Button = %Install
@onready var poll: Timer = %Poll

# --- State ---

var _phase: String = "idle"
var _available_version: String = ""
var _notes_ru: String = ""
var _notes_en: String = ""
var _size: float = 0.0
var _downloaded: float = 0.0
var _reading: bool = false
var _target_version: String = ""
var _waiting_for_service: bool = false

# --- Lifecycle ---

func _ready() -> void:
	super._ready()
	check.pressed.connect(_on_check_pressed)
	install.pressed.connect(_on_install_pressed)
	poll.timeout.connect(_refresh)
	SB.app_update_install_finished.connect(_on_install_finished)
	SB.vpn_state_changed.connect(_on_vpn_state_changed)
	SD.language_changed.connect(_present)
	_present()


# --- Handlers ---

func _on_check_pressed() -> void:
	open(true)


func _on_vpn_state_changed(view: VpnView) -> void:
	_present_install_hint(view)
	if _waiting_for_service and view.synchronized and is_visible_in_tree() and VpnControl.release_update_api() != null:
		open()


func _on_install_pressed() -> void:
	if _busy():
		return
	if _phase in ["manual", "unavailable"]:
		if OS.shell_open(RELEASES) != OK:
			VpnControl.report_update_error(Constants.ErrorCode.UPDATE_RELEASE_OPEN_FAILED)
		return
	if _available_version.is_empty():
		return
	var api: VpnApiClient = VpnControl.release_update_api()
	if api == null:
		_show_connection_error()
		return
	_target_version = _available_version
	if _phase in ["ready", "install_failed"]:
		_verify_and_install()
		return
	_downloaded = 0.0
	_set_phase("starting_download")
	_accept(await api.download_update(_target_version))


func _on_install_finished(phase: String) -> void:
	if _phase not in ["installing", "permission_required", "installer_opened"]:
		return
	if phase == "permission_granted":
		_verify_and_install()
	else:
		if phase not in ["permission_required", "installer_opened"]:
			_target_version = ""
		_set_phase(phase)


# --- Public ---

func check_at_startup(api: VpnApiClient) -> String:
	_set_phase("checking")
	var response: VpnApiClient.Response = await api.check_for_update(_installed_version())
	if not is_inside_tree():
		return ""
	# Opening the page during the request shares this check. Keep failures
	# silent while the user is elsewhere.
	if not is_visible_in_tree():
		if response.outcome != VpnApiClient.Outcome.OK or not response.body is Dictionary \
				or response.body.get("phase") not in ["available", "ready", "manual"]:
			_set_phase("idle")
			return ""
	_accept(response)
	return _available_version if _phase in ["available", "ready", "manual"] else ""


func open(user_requested: bool = false) -> void:
	if _busy():
		return
	var api: VpnApiClient = VpnControl.release_update_api()
	_waiting_for_service = api == null
	if _waiting_for_service:
		if user_requested:
			_show_connection_error()
		else:
			_set_phase("connection_failed")
		return
	_available_version = ""
	_set_phase("checking")
	_accept(await api.check_for_update(_installed_version()))


# --- Private ---

func _busy() -> bool:
	return _phase == "checking" or _update_in_progress()


func _update_in_progress() -> bool:
	return _phase in ["starting_download", "downloading", "verifying", "installing", "permission_required", "installer_opened"]


func _refresh() -> void:
	var api: VpnApiClient = VpnControl.release_update_api()
	if api == null:
		_show_connection_error()
		return
	if _reading:
		return
	_reading = true
	var response: VpnApiClient.Response = await api.update_status()
	_reading = false
	# A state read can finish after the user initiated a different action.
	if _phase == "downloading":
		_accept(response)


func _verify_and_install() -> void:
	var api: VpnApiClient = VpnControl.release_update_api()
	if api == null:
		_show_connection_error()
		return
	_set_phase("verifying")
	_accept(await api.verify_update(_target_version), true)


func _accept(response: VpnApiClient.Response, verified_for_install: bool = false) -> void:
	if response.outcome != VpnApiClient.Outcome.OK or not response.body is Dictionary:
		_show_connection_error()
		return
	var state: Dictionary = response.body
	var phase: String = String(state.get("phase", "connection_failed"))
	var version: String = String(state.get("version", ""))
	if OS.has_feature("android") and phase in ["manual", "unavailable"]:
		_target_version = ""
		_available_version = ""
		_set_phase("apk_unavailable")
		return
	if phase == "version_changed" or (not _target_version.is_empty() and version != _target_version):
		_target_version = ""
		_available_version = ""
		_set_phase("version_changed")
		VpnControl.report_update_error(Constants.ErrorCode.UPDATE_VERSION_CHANGED, true, Constants.AlertKind.WARNING)
		return
	_available_version = version
	_notes_ru = String(state.get("notes_ru", ""))
	_notes_en = String(state.get("notes_en", ""))
	_size = float(state.get("size", 0))
	_downloaded = float(state.get("downloaded", 0))
	if phase == "ready" and not _target_version.is_empty():
		if verified_for_install:
			var path: String = String(state.get("path", ""))
			_set_phase("installing")
			install_requested.emit(path, version)
		else:
			_verify_and_install()
		return
	if phase != "downloading":
		_target_version = ""
	_set_phase(phase)
	if phase in ["check_failed", "download_failed"]:
		var error_code: int = Constants.ErrorCode.UPDATE_DOWNLOAD_FAILED
		if phase == "check_failed":
			error_code = Constants.ErrorCode.UPDATE_CHECK_FAILED
		elif verified_for_install:
			error_code = Constants.ErrorCode.UPDATE_VERIFY_FAILED
		var failure: Variant = state.get("error")
		if failure is Dictionary:
			error_code = VpnError.read_code(failure.get("code"), error_code)
		VpnControl.report_update_error(error_code, false)


func _set_phase(phase: String) -> void:
	_phase = phase
	if _phase == "downloading":
		if poll.is_stopped():
			poll.start()
	else:
		poll.stop()
	_present()


func _show_connection_error() -> void:
	_target_version = ""
	_set_phase("connection_failed")
	VpnControl.report_update_error(Constants.ErrorCode.UPDATE_CONTROL_FAILED)


func _present() -> void:
	version_label.text = tr("Текущая версия %s") % _installed_version()
	var updating: bool = _update_in_progress()
	check.text = tr("Проверить")
	check.visible = not updating
	check.disabled = _busy()
	var manual: bool = _phase in ["manual", "unavailable"]
	install.visible = manual or (not _available_version.is_empty() and _phase in ["available", "ready", "download_failed", "install_failed"])
	install.text = tr("Открыть GitHub") if manual else tr("Установить %s") % _available_version
	if OS.has_feature("android") and _phase in ["available", "download_failed"]:
		install.text = tr("Скачать APK")
	_present_install_hint(VpnControl.view)
	var changes: String = _notes_en if SD.language == "en" else _notes_ru
	notes_section.visible = not changes.is_empty() and not _available_version.is_empty() and (install.visible or updating)
	notes.text = "• " + changes.replace("\n", "\n• ") if notes_section.visible else ""
	progress.visible = updating
	if updating:
		_present_progress()
	var message: String = _status_text()
	var value: String = message if _available_version.is_empty() else _available_version
	status.text = tr("Доступная версия: %s") % ("—" if value.is_empty() else value)
	var status_style: StringName = &"KitMuted"
	if _phase == "checking":
		status_style = &"KitWarningText"
	elif not _available_version.is_empty():
		status_style = &"KitSuccessText"
	status.theme_type_variation = status_style


func _present_install_hint(view: VpnView) -> void:
	install_hint.text = tr("При установке VPN отключится")
	install_hint.visible = install.visible and _phase not in ["manual", "unavailable"] and view.synchronized and view.snapshot.is_active()


func _present_progress() -> void:
	match _phase:
		"starting_download", "downloading":
			if _size <= 0.0:
				progress.present(0.0, tr("Скачиваем файл…"))
				return
			var downloaded: float = clampf(_downloaded, 0.0, _size)
			var total_mb: int = ceili(_size / BYTES_PER_MB)
			var downloaded_mb: int = total_mb if downloaded == _size else floori(downloaded / BYTES_PER_MB)
			progress.present(100.0 * downloaded / _size, tr("%d/%d МБ") % [downloaded_mb, total_mb])
		"verifying":
			progress.present(100.0, tr("Проверяем файл…"))
		"installing":
			progress.present(100.0, tr("Запускаем установщик…"))
		"permission_required", "installer_opened":
			progress.present(100.0, tr("Установка обновления…"))


func _status_text() -> String:
	match _phase:
		"checking":
			return tr("проверяем…")
		"current":
			return tr("отсутствует")
		"check_failed":
			return tr("не удалось проверить")
		"version_changed":
			return tr("проверьте заново")
		"connection_failed":
			return tr("нет связи")
		"unavailable":
			return tr("на GitHub")
		"apk_unavailable":
			return tr("APK недоступен")
	return ""


func _installed_version() -> String:
	return String(ProjectSettings.get_setting("application/config/version"))
