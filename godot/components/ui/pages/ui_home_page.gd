class_name HomePage extends KitHome

# --- Constants ---

const CONNECTION_CHECK_DIALOG: PackedScene = preload("res://components/ui/connection_check_dialog/ui_connection_check_dialog.tscn")

# --- State ---

var dialog_manager: DialogManager
var _view: VpnView = VpnView.new()
var _profile_signature: String = ""
var _command_error: int = Constants.ErrorCode.NONE

# --- Lifecycle ---

func _ready() -> void:
	super._ready()
	connection_check_requested.connect(_on_connection_check_requested)
	power_requested.connect(_on_power_requested)
	profile_selected.connect(_on_profile_selected)
	mascot_petted.connect(SB.sfx_play_requested.emit.bind(Constants.Sfx.MASCOT, 0.04, 0.38))
	SB.operation_finished.connect(_on_operation_finished)
	SB.vpn_power_intent_changed.connect(refresh_appearance)
	SD.language_changed.connect(refresh_appearance)

# --- Handlers ---

func _on_connection_check_requested() -> void:
	if dialog_manager.is_open:
		return
	var profile_id: String = _view.snapshot.active_profile_id if _view.snapshot.is_active() else SD.selected_profile_id
	var host: String = ""
	for item: ProfileInfo in _view.profiles:
		if item.id == profile_id:
			host = item.server_host()
			break
	dialog_manager.open_dialog(CONNECTION_CHECK_DIALOG, {"view": _view, "host": host})


func _on_power_requested() -> void:
	if VpnControl.power_intent == Constants.PowerIntent.CONNECT or _view.snapshot.is_active():
		SB.disconnection_requested.emit()
	elif available_profiles.is_empty():
		import_requested.emit()
	elif profile.selected >= 0 and profile.selected < available_profiles.size():
		var id: String = available_profiles[profile.selected].id
		if not _view.can_connect_profile(id):
			return
		_command_error = Constants.ErrorCode.NONE
		SB.app_notice_requested.emit("", Constants.AlertKind.ERROR)
		SB.connection_requested.emit(id)


func _on_profile_selected(index: int) -> void:
	if index < 0 or index >= available_profiles.size():
		return
	SD.select_profile(available_profiles[index].id)
	present_view(_view)


func _on_operation_finished(_message: String, error_code: int, connection_command: bool) -> void:
	if connection_command:
		_command_error = error_code
		refresh_appearance()

# --- Public ---

func present_view(next: VpnView) -> void:
	if not next.synchronized or not _view.synchronized or next.instance_id != _view.instance_id \
			or next.snapshot.state != _view.snapshot.state or next.snapshot.session_id != _view.snapshot.session_id:
		_command_error = Constants.ErrorCode.NONE
	_view = next
	var signature: String = VpnPresentation.profile_signature(next, SD.selected_profile_id)
	if signature != _profile_signature:
		_profile_signature = signature
		var active_id: String = next.active_profile_id()
		var preferred: String = active_id if not active_id.is_empty() else SD.selected_profile_id
		var items: Array[ProfileInfo] = next.available_profiles()
		var selected: int = items.find_custom(func(item: ProfileInfo) -> bool: return item.id == preferred)
		present_profiles(items, maxi(0, selected))
	refresh_appearance()


func refresh_appearance() -> void:
	present(_view, _command_error, VpnControl.power_intent)
