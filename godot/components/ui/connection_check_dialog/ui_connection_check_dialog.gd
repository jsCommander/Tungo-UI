extends BaseDialog

# --- @onready ---

@onready var connection: CheckValue = %Connection
@onready var vps: CheckValue = %VPS
@onready var youtube: CheckValue = %YouTube
@onready var discord: CheckValue = %Discord
@onready var scanner: CheckValue = %Scanner
@onready var rows: Array[CheckValue] = [connection, vps, youtube, discord, scanner]
@onready var results_grid: GridContainer = %ResultsGrid
@onready var browser_check: KitExternalLink = %BrowserCheck
@onready var actions: BoxContainer = %Actions
@onready var check: Button = %Check
@onready var close: Button = %Close
@onready var deadline: Timer = %Deadline

# --- State ---

var _view: VpnView
var _previous_check: String
var _session: String
var _check_error: String
var _service_unavailable: bool

# --- Lifecycle ---

func _ready() -> void:
	for row: CheckValue in rows:
		row.add_to_grid(results_grid)
	close.pressed.connect(close_dialog.bind({}))
	check.pressed.connect(_on_check_pressed)
	deadline.timeout.connect(_finish_with_error.bind("Служба не вернула результат проверки.", false))
	SB.vpn_state_changed.connect(_present)
	SB.availability_check_rejected.connect(_on_check_rejected)
	get_viewport().size_changed.connect(_on_viewport_resized)
	_on_viewport_resized()

# --- Handlers ---

func _on_viewport_resized() -> void:
	var compact: bool = Constants.density_for_width(get_viewport_rect().size.x) == Constants.UiDensity.COMPACT
	actions.vertical = compact
	results_grid.columns = 2 if compact else 3
	for row: CheckValue in rows:
		row.apply_compact_layout(compact)


func _on_check_pressed() -> void:
	if check.disabled:
		return
	_session = _view.snapshot.session_id
	_previous_check = _checked_at(_view.snapshot.availability)
	deadline.start()
	_check_error = ""
	_service_unavailable = false
	_present(_view)
	SB.availability_check_requested.emit()


func _on_check_rejected(message: String, service_unavailable: bool) -> void:
	if not deadline.is_stopped():
		_finish_with_error(message if not message.is_empty() else "Не удалось запустить проверку.", service_unavailable)

# --- Public ---

func set_data(data: Dictionary) -> void:
	var host: String = data["host"]
	browser_check.visible = not host.is_empty()
	browser_check.url = "https://cheburcheck.ru/check?target=" + host.uri_encode() if browser_check.visible else ""
	_present(data["view"] as VpnView)

# --- Private ---

func _present(view: VpnView) -> void:
	_view = view
	var connected: bool = view.synchronized and view.snapshot.state == Constants.ConnectionState.CONNECTED
	var availability: VpnAvailability = view.snapshot.availability
	var fresh_result: bool = connected and view.snapshot.session_id == _session and _checked_at(availability) != _previous_check
	if fresh_result:
		_check_error = ""
		_service_unavailable = false
	if not connected or view.snapshot.session_id != _session or fresh_result:
		deadline.stop()
	var checking: bool = not deadline.is_stopped()
	var connection_text: String = "Статус недоступен" if _service_unavailable else VpnPresentation.diagnostic_connection(view)
	var connection_tone: Constants.AlertKind = Constants.AlertKind.INFO
	if _service_unavailable or not view.synchronized or view.snapshot.state == Constants.ConnectionState.ERROR:
		connection_tone = Constants.AlertKind.ERROR
	elif connected:
		connection_tone = Constants.AlertKind.SUCCESS
	elif view.snapshot.state == Constants.ConnectionState.RECONNECTING:
		connection_tone = Constants.AlertKind.WARNING
	connection.present(connection_text, false, _check_error if _service_unavailable else "", connection_tone)
	if not connected or not _check_error.is_empty():
		availability = null
	var waiting_text: String = "—" if not connected else "Не проверено"
	vps.present_download(availability.vps if availability != null else null, waiting_text, checking, _check_error)
	youtube.present_download(availability.youtube if availability != null else null, waiting_text, checking, _check_error)
	discord.present_download(availability.discord if availability != null else null, waiting_text, checking, _check_error)
	scanner.present(_list_result(availability), checking, _check_error, _list_tone(availability))
	check.disabled = not connected or checking


func _checked_at(availability: VpnAvailability) -> String:
	return availability.manual_checked_at if availability != null else ""


func _list_result(availability: VpnAvailability) -> String:
	if availability == null or availability.list_status.is_empty():
		return "Нет результата"
	match availability.list_status:
		"listed":
			return "Найден в списках"
		"not_listed":
			return "В списках не найден"
		_:
			return "Не удалось проверить"


func _list_tone(availability: VpnAvailability) -> Constants.AlertKind:
	if availability == null or availability.list_status.is_empty():
		return Constants.AlertKind.INFO if _check_error.is_empty() else Constants.AlertKind.ERROR
	return Constants.AlertKind.SUCCESS if availability.list_status == "not_listed" else Constants.AlertKind.ERROR


func _finish_with_error(message: String, service_unavailable: bool) -> void:
	deadline.stop()
	_check_error = message
	_service_unavailable = service_unavailable
	_present(_view)
