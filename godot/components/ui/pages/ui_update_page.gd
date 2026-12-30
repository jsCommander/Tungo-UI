class_name UpdatePage extends KitSection

# --- Constants ---

const BYTES_PER_MB: float = 1_000_000.0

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

# --- State ---

var _updates: ReleaseUpdates

# --- Lifecycle ---

func _ready() -> void:
	super._ready()
	SB.vpn_state_changed.connect(_present_install_hint)
	SB.connection_changed.connect(_present_install_hint)
	SD.language_changed.connect(_present)

# --- Public ---

func configure(updates: ReleaseUpdates) -> void:
	_updates = updates
	check.pressed.connect(updates.open.bind(true))
	install.pressed.connect(updates.install)
	updates.changed.connect(_present)
	_present()

# --- Private ---

func _present() -> void:
	version_label.text = tr("Текущая версия %s") % Constants.VERSION
	var updating: bool = _updates.update_in_progress()
	check.text = tr("Проверить")
	check.visible = not updating
	check.disabled = _updates.busy()
	var manual: bool = _updates.phase in ["manual", "unavailable"]
	install.visible = manual or (not _updates.available_version.is_empty() and _updates.phase in ["available", "ready", "download_failed", "install_failed"])
	install.text = tr("Открыть GitHub") if manual else tr("Установить %s") % _updates.available_version
	if OS.has_feature("android") and _updates.phase in ["available", "download_failed"]:
		install.text = tr("Скачать APK")
	_present_install_hint(VpnControl.view)
	var changes: String = _updates.notes_en if SD.language == "en" else _updates.notes_ru
	notes_section.visible = not changes.is_empty() and not _updates.available_version.is_empty() and (install.visible or updating)
	notes.text = "• " + changes.replace("\n", "\n• ") if notes_section.visible else ""
	progress.visible = updating
	if updating:
		_present_progress()
	var message: String = _status_text()
	var value: String = message if _updates.available_version.is_empty() else _updates.available_version
	status.text = tr("Доступная версия: %s") % ("—" if value.is_empty() else value)
	var status_style: StringName = &"KitMuted"
	if _updates.phase == "checking":
		status_style = &"KitWarningText"
	elif not _updates.available_version.is_empty():
		status_style = &"KitSuccessText"
	status.theme_type_variation = status_style


func _present_install_hint(view: VpnView) -> void:
	install_hint.text = tr("При установке VPN отключится")
	install_hint.visible = install.visible and _updates.phase not in ["manual", "unavailable"] and view.synchronized and view.snapshot.is_active()


func _present_progress() -> void:
	match _updates.phase:
		"starting_download", "downloading":
			if _updates.size <= 0.0:
				progress.present(0.0, tr("Скачиваем файл…"))
				return
			var downloaded: float = clampf(_updates.downloaded, 0.0, _updates.size)
			var total_mb: int = ceili(_updates.size / BYTES_PER_MB)
			var downloaded_mb: int = total_mb if downloaded == _updates.size else floori(downloaded / BYTES_PER_MB)
			progress.present(100.0 * downloaded / _updates.size, tr("%d/%d МБ") % [downloaded_mb, total_mb])
		"verifying":
			progress.present(100.0, tr("Проверяем файл…"))
		"installing":
			progress.present(100.0, tr("Запускаем установщик…"))
		"permission_required", "installer_opened":
			progress.present(100.0, tr("Установка обновления…"))


func _status_text() -> String:
	match _updates.phase:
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
