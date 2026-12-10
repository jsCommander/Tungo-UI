extends BaseLevel

# --- Constants ---

const IMPORT_DIALOG: PackedScene = preload("res://components/ui/import_dialog/ui_import_dialog.tscn")
const CONFIRM_DIALOG: PackedScene = preload("res://components/ui/confirm_dialog/ui_confirm_dialog.tscn")
const MASCOT_CLICK: AudioStream = preload("res://assets/audio/mascot/click_001.ogg")

# --- @onready ---

@onready var ui: AppShell = %UI
@onready var tray: DesktopTray = %Tray
@onready var audio: BaseAudioManager = %Audio

# --- State ---

var _quitting: bool = false
var _old_auto_quit: bool = true
var _in_tray: bool = false
var _last_state: Constants.ConnectionState = Constants.ConnectionState.DISCONNECTED
var _last_sync_message: String = ""

# --- Lifecycle ---

func _ready() -> void:
	super._ready()
	ui.import_requested.connect(_on_import_requested)
	ui.connection_requested.connect(_on_connection_requested)
	ui.disconnection_requested.connect(_on_disconnection_requested)
	ui.profile_delete_requested.connect(_on_delete_requested)
	ui.logs_clear_requested.connect(_on_logs_clear_requested)
	ui.logs_export_requested.connect(_on_logs_export_requested)
	ui.journal_requested.connect(_on_journal_requested)
	ui.journal_export_requested.connect(VPN.export_journal)
	ui.mascot_petted.connect(_on_mascot_petted)
	ui.routing_requested.connect(_on_routing_requested)
	ui.app_catalog_requested.connect(_on_app_catalog_requested)
	audio.register_sfx(0, MASCOT_CLICK)
	SB.vpn_changed.connect(_on_vpn_changed)
	SB.operation_finished.connect(_on_operation_finished)
	SB.local_logs_changed.connect(_on_local_logs_changed)
	SB.logs_exported.connect(ui.finish_logs_export)
	SB.journal_received.connect(ui.present_journal)
	SB.journal_query_failed.connect(ui.finish_journal_query)
	SB.journal_export_ready.connect(ui.present_journal_export)
	SB.app_catalog_changed.connect(_on_app_catalog_changed)
	SB.routing_saved.connect(_on_routing_saved)
	SD.appearance_changed.connect(_on_appearance_changed)
	VPN.stopped.connect(_on_stopped)
	_old_auto_quit = get_tree().auto_accept_quit
	get_tree().auto_accept_quit = false
	get_window().close_requested.connect(_on_close_requested)
	get_window().go_back_requested.connect(_on_close_requested)
	tray.action_requested.connect(_on_tray_action)
	tray.availability_changed.connect(_on_tray_availability_changed)
	_on_appearance_changed()
	_on_vpn_changed(VPN.view)
	_on_local_logs_changed()
	_on_app_catalog_changed()
	SB.ui_event.emit("APP", "Интерфейс открыт")


func _exit_tree() -> void:
	get_tree().auto_accept_quit = _old_auto_quit


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_IN and is_node_ready() and not _quitting:
		if _in_tray:
			_show_window()
		elif get_window().mode == Window.MODE_MINIMIZED:
			get_window().mode = Window.MODE_WINDOWED

# --- Handlers ---

func _on_import_requested() -> void:
	SB.ui_event.emit("PROFILES", "Открыта форма импорта")
	ui.set_modal_active(true)
	await open_modal(IMPORT_DIALOG)
	ui.set_modal_active(false)


func _on_connection_requested(profile_id: String) -> void:
	ui.show_notice("")
	SB.connection_requested.emit(profile_id)


func _on_disconnection_requested() -> void:
	SB.disconnection_requested.emit()


func _on_delete_requested(profile_id: String) -> void:
	ui.set_modal_active(true)
	var result: Dictionary = await open_modal(CONFIRM_DIALOG)
	ui.set_modal_active(false)
	if result.get("confirmed", false):
		SB.profile_delete_requested.emit(profile_id)


func _on_logs_clear_requested() -> void:
	VPN.clear_logs()


func _on_logs_export_requested(content: String) -> void:
	VPN.export_logs(content)


func _on_journal_requested(query: JournalQuery) -> void:
	VPN.query_journal(query)


func _on_routing_requested(settings: AppRoutingSettings, reset: bool) -> void:
	SB.routing_requested.emit(settings, reset)


func _on_app_catalog_requested() -> void:
	SB.app_catalog_requested.emit()


func _on_app_catalog_changed() -> void:
	ui.routing_page.present_catalog(VPN.apps, VPN.apps_received, VPN.apps_loading, VPN.apps_message)


func _on_routing_saved(message: String) -> void:
	ui.routing_page.finish_save(message)


func _on_mascot_petted() -> void:
	if SD.mascot_sound:
		audio.play_sfx(0, 0.03, 0.25)


func _on_vpn_changed(view: VpnView) -> void:
	ui.present(view)
	tray.present(view, ui.status_label.text)
	if _in_tray and ((view.snapshot.state == Constants.ConnectionState.ERROR and _last_state != view.snapshot.state)
		or (not view.sync_message.is_empty() and view.sync_message != _last_sync_message)):
		_show_window()
	_last_state = view.snapshot.state
	_last_sync_message = view.sync_message


func _on_operation_finished(message: String) -> void:
	if _quitting and not message.is_empty():
		_quitting = false
	if _in_tray and not message.is_empty():
		_show_window()
	ui.show_notice(message)


func _on_local_logs_changed() -> void:
	ui.present_local_logs(VPN.local_logs)


func _on_appearance_changed() -> void:
	ui.apply_appearance()
	dialog_manager.dialog_root.theme = SD.current_theme()


func _on_close_requested() -> void:
	if OS.has_feature("android"):
		VPN.detach_ui()
		get_tree().quit()
	elif tray.available:
		_in_tray = true
		if tray.hide_window(get_window()):
			ui.hide()
	else:
		quit_application()


func _on_tray_action(id: int) -> void:
	match id:
		0:
			_show_window()
		1:
			if _quitting or not VPN.view.synchronized or VPN.view.profiles.is_empty() or VPN.view.snapshot.state == Constants.ConnectionState.DISCONNECTING:
				return
			if VPN.view.snapshot.is_active():
				SB.disconnection_requested.emit()
			else:
				SB.connection_requested.emit(SD.selected_profile_id)
		2:
			quit_application()


func _on_tray_availability_changed(available: bool) -> void:
	if not available and _in_tray:
		_show_window()
		ui.show_notice("Системный трей недоступен. Окно TunGo восстановлено.", Constants.AlertKind.INFO)


func _on_stopped() -> void:
	if _quitting:
		get_tree().quit()

# --- Public ---

func quit_application() -> void:
	if _quitting:
		return
	_quitting = true
	ui.show_notice("Завершение VPN и очистка сетевых ресурсов…", Constants.AlertKind.INFO)
	VPN.shutdown()

# --- Private ---

func _show_window() -> void:
	_in_tray = false
	ui.show()
	tray.restore_window(get_window())
