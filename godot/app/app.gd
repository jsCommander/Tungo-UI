class_name TunGoApp extends Node2D

# --- Exports ---

@export var app_view: PackedScene

# --- @onready ---

@onready var tray: DesktopTray = %Tray

# --- State ---

var _active_view: Node
var _quitting: bool = false
var _old_auto_quit: bool = true
var _in_tray: bool = false
var _last_state: Constants.ConnectionState = Constants.ConnectionState.DISCONNECTED
var _last_sync_message: String = ""

# --- Lifecycle ---

func _ready() -> void:
	SB.vpn_state_changed.connect(_on_vpn_state_changed)
	SB.operation_finished.connect(_on_operation_finished)
	SB.vpn_stopped.connect(_on_stopped)
	# The request can come from an input handler inside the view being replaced.
	SB.app_view_requested.connect(_on_app_view_requested, CONNECT_DEFERRED)
	SB.app_close_requested.connect(_on_close_requested)
	_old_auto_quit = get_tree().auto_accept_quit
	get_tree().auto_accept_quit = false
	get_window().close_requested.connect(_on_close_requested)
	tray.action_requested.connect(_on_tray_action)
	tray.availability_changed.connect(_on_tray_availability_changed)
	if app_view != null:
		_replace_app_view(app_view)
	_on_vpn_state_changed(VpnControl.view)
	SB.journal_ui_event.emit("APP", "Интерфейс открыт")


func _exit_tree() -> void:
	get_tree().auto_accept_quit = _old_auto_quit


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_IN and is_node_ready() and not _quitting:
		if _in_tray:
			_show_window()
		elif get_window().mode == Window.MODE_MINIMIZED:
			get_window().mode = Window.MODE_WINDOWED

# --- Handlers ---

func _on_app_view_requested(scene_path: String) -> void:
	if _quitting:
		return
	var path: String = scene_path.strip_edges()
	if is_instance_valid(_active_view) and app_view.resource_path == path:
		return
	if path.is_empty() or not ResourceLoader.exists(path, "PackedScene"):
		SB.app_notice_requested.emit("Сцена интерфейса не найдена.", Constants.AlertKind.ERROR)
		return
	var scene: PackedScene = ResourceLoader.load(path, "PackedScene") as PackedScene
	if scene == null:
		SB.app_notice_requested.emit("Не удалось загрузить сцену интерфейса.", Constants.AlertKind.ERROR)
		return
	_replace_app_view(scene)


func _on_vpn_state_changed(view: VpnView) -> void:
	tray.present(view, VpnPresentation.status(view))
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


func _on_close_requested() -> void:
	if OS.has_feature("android"):
		SB.vpn_detach_requested.emit()
		get_tree().quit()
	elif tray.available:
		_in_tray = true
		tray.hide_window(get_window())
	else:
		quit_application()


func _on_tray_action(id: int) -> void:
	match id:
		0:
			_show_window()
		1:
			var view: VpnView = VpnControl.view
			if _quitting or not view.synchronized or view.profiles.is_empty() or view.snapshot.state == Constants.ConnectionState.DISCONNECTING:
				return
			if view.snapshot.is_active():
				SB.disconnection_requested.emit()
			else:
				SB.connection_requested.emit(SD.selected_profile_id)
		2:
			quit_application()


func _on_tray_availability_changed(available: bool) -> void:
	if not available and _in_tray:
		_show_window()
		SB.app_notice_requested.emit("Системный трей недоступен. Окно TunGo восстановлено.", Constants.AlertKind.INFO)


func _on_stopped() -> void:
	if _quitting:
		get_tree().quit()

# --- Public ---

func quit_application() -> void:
	if _quitting:
		return
	_quitting = true
	SB.app_notice_requested.emit("Завершение VPN и очистка сетевых ресурсов…", Constants.AlertKind.INFO)
	SB.vpn_shutdown_requested.emit()

# --- Private ---

func _replace_app_view(scene: PackedScene) -> void:
	var next: Node = scene.instantiate() if scene.can_instantiate() else null
	if next == null:
		SB.app_notice_requested.emit("Не удалось создать интерфейс из сцены.", Constants.AlertKind.ERROR)
		return
	if is_instance_valid(_active_view):
		_active_view.free()
	app_view = scene
	_active_view = next
	add_child(_active_view)


func _show_window() -> void:
	_in_tray = false
	tray.restore_window(get_window())
