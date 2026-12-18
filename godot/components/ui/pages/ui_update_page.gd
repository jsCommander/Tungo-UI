class_name UpdatePage extends KitSection

# --- Constants ---

const RELEASES: String = "https://github.com/jsCommander/Tungo-UI/releases/latest"

# --- Signals ---

signal install_requested(path: String)

# --- @onready ---

@onready var version_label: Label = %Version
@onready var status: Label = %Status
@onready var detail: Label = %Detail
@onready var progress: ProgressBar = %Progress
@onready var check: Button = %Check
@onready var install: Button = %Install
@onready var poll: Timer = %Poll

# --- State ---

var _phase: String = "idle"
var _available_version: String = ""
var _size: float = 0.0
var _downloaded: float = 0.0
var _path: String = ""
var _reading: bool = false
var _waiting_for_service: bool = false
var _store_host: Object
var _installed_code: int = 0

# --- Lifecycle ---

func _ready() -> void:
	super._ready()
	check.pressed.connect(_on_check_pressed)
	install.pressed.connect(_on_install_pressed)
	poll.timeout.connect(_refresh)
	SB.app_update_install_failed.connect(_on_install_failed)
	SB.vpn_state_changed.connect(_on_vpn_state_changed)
	SD.language_changed.connect(_present)
	if OS.has_feature("android") and Engine.has_singleton("TunGoPlatform"):
		var platform: Object = Engine.get_singleton("TunGoPlatform")
		if platform.has_method("has_update_store") and bool(platform.call("has_update_store")):
			_store_host = platform
		if platform.has_method("installed_version_code"):
			_installed_code = int(platform.call("installed_version_code"))
	_present()


# --- Handlers ---

func _on_check_pressed() -> void:
	if _store_host != null:
		if not bool(_store_host.call("open_update_store")):
			_set_phase("store_failed")
		return
	open()


func _on_vpn_state_changed(view: VpnView) -> void:
	if _waiting_for_service and view.synchronized and is_visible_in_tree() and VpnControl.release_update_api() != null:
		open()


func _on_install_pressed() -> void:
	if _phase in ["manual", "unavailable"]:
		OS.shell_open(RELEASES)
		return
	var api: VpnApiClient = VpnControl.release_update_api()
	if api == null:
		_set_phase("connection_failed")
		return
	if _phase in ["ready", "install_failed"]:
		_set_phase("installing")
		_accept(await api.verify_update())
		if _phase == "ready":
			_set_phase("installing")
			install_requested.emit(_path)
			if OS.has_feature("android") and _phase == "installing":
				_set_phase("ready")
		return
	_set_phase("starting_download")
	_accept(await api.download_update())


func _on_install_failed() -> void:
	_set_phase("install_failed")


# --- Public ---

func open() -> void:
	if _store_host != null or _busy():
		return
	var api: VpnApiClient = VpnControl.release_update_api()
	_waiting_for_service = api == null
	if _waiting_for_service:
		_set_phase("connection_failed")
		return
	_available_version = ""
	_set_phase("checking")
	_accept(await api.check_for_update(_installed_version(), _installed_code))


# --- Private ---

func _busy() -> bool:
	return _phase in ["checking", "starting_download", "downloading", "installing"]


func _refresh() -> void:
	var api: VpnApiClient = VpnControl.release_update_api()
	if api == null:
		_set_phase("connection_failed")
		return
	if _reading:
		return
	_reading = true
	var response: VpnApiClient.Response = await api.update_status()
	_reading = false
	# A state read can finish after the user initiated a different action.
	if _phase == "downloading":
		_accept(response)


func _accept(response: VpnApiClient.Response) -> void:
	if response.outcome != VpnApiClient.Outcome.OK or not response.body is Dictionary:
		_set_phase("connection_failed")
		return
	var state: Dictionary = response.body
	_available_version = String(state.get("version", ""))
	_size = float(state.get("size", 0))
	_downloaded = float(state.get("downloaded", 0))
	_path = String(state.get("path", ""))
	_set_phase(String(state.get("phase", "connection_failed")))


func _set_phase(phase: String) -> void:
	_phase = phase
	if _phase == "downloading":
		if poll.is_stopped():
			poll.start()
	else:
		poll.stop()
	_present()


func _present() -> void:
	version_label.text = tr("Текущая версия %s") % _installed_version()
	check.text = tr("Проверить") if _store_host == null else tr("Открыть магазин")
	check.disabled = _busy()
	install.visible = _phase in ["available", "ready", "download_failed", "install_failed", "manual", "unavailable"]
	install.text = tr("Установить")
	if _phase == "ready":
		install.text = tr("Продолжить")
	elif _phase in ["manual", "unavailable"]:
		install.text = tr("Открыть GitHub")
	progress.visible = _phase == "downloading"
	progress.value = 100.0 * _downloaded / _size if _size > 0 else 0.0
	var message: String = _status_text()
	var value: String = message if _available_version.is_empty() else _available_version
	status.text = tr("Доступная версия: %s") % ("—" if value.is_empty() else value)
	var status_color: Color = status.get_theme_color("font_color", "KitStatusCaption")
	if _phase == "checking":
		status_color = status.get_theme_color("log_warn", "AppDarkJournal")
	elif not _available_version.is_empty():
		status_color = status.get_theme_color("log_core", "AppDarkJournal")
	status.add_theme_color_override("font_color", status_color)
	detail.text = message
	detail.visible = not _available_version.is_empty() and not message.is_empty()


func _status_text() -> String:
	if _store_host != null:
		return tr("магазин недоступен") if _phase == "store_failed" else tr("в магазине")
	match _phase:
		"checking":
			return tr("проверяем…")
		"current":
			return tr("отсутствует")
		"starting_download", "downloading":
			return tr("Скачиваем…")
		"ready":
			return tr("При установке VPN отключится")
		"installing":
			return tr("Запускаем установщик…")
		"download_failed":
			return tr("Не удалось загрузить обновление")
		"install_failed":
			return tr("Не удалось начать установку")
		"check_failed":
			return tr("не удалось проверить")
		"connection_failed":
			return tr("нет связи")
		"unavailable":
			return tr("на GitHub")
	return ""


func _installed_version() -> String:
	return String(ProjectSettings.get_setting("application/config/version"))
