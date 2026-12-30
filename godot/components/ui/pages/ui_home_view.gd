class_name HomeView extends RefCounted

# --- State ---

var received: bool
var enabled: bool
var has_profiles: bool
var stats: ConnectionStats
var status: String
var tooltip: String
var connected: bool
var checking: bool
var failed: bool
var state: String
var stopping: bool
var disconnect: bool
var hero_status: String
var pending: bool
var error_code: int

# --- Lifecycle ---

func _init(view: VpnView, available: bool, command_error_code: int, intent: Constants.PowerIntent) -> void:
	received = view.received
	enabled = view.synchronized
	has_profiles = available
	stats = view.snapshot.stats
	status = VpnPresentation.status(view)
	var snapshot: ConnectionSnapshot = view.snapshot
	connected = view.synchronized and snapshot.state == "connected"
	checking = view.is_checking_status()
	failed = snapshot.state == "error" or not view.sync_message.is_empty()
	state = "error" if failed else snapshot.state
	stopping = intent == Constants.PowerIntent.DISCONNECT or state == "disconnecting"
	disconnect = snapshot.is_active() or intent != Constants.PowerIntent.NONE
	var connect_requested: bool = view.synchronized and intent == Constants.PowerIntent.CONNECT and not snapshot.is_active()
	hero_status = status
	pending = checking
	if view.synchronized:
		if stopping:
			hero_status = TranslationServer.translate("Отключение…")
		elif connect_requested or state == "connecting":
			hero_status = TranslationServer.translate("Подключение")
		pending = connect_requested or stopping or state in [
			"connecting", "reconnecting", "restarting",
		]
	error_code = command_error_code
	if error_code == Constants.ErrorCode.NONE and not connect_requested and not checking:
		error_code = VpnPresentation.connection_error_code(view)
	tooltip = view.sync_message
	if tooltip.is_empty() and snapshot.last_error != null:
		tooltip = VpnPresentation.error_message(snapshot.last_error.code)
