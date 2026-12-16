extends BaseDialog

# --- @onready ---

@onready var vps: CheckValue = %VPS
@onready var youtube: CheckValue = %YouTube
@onready var discord: CheckValue = %Discord
@onready var scanner: CheckValue = %Scanner
@onready var rows: Array[CheckValue] = [vps, youtube, discord, scanner]
@onready var results_grid: GridContainer = %ResultsGrid
@onready var browser_check: KitExternalLink = %BrowserCheck
@onready var actions: BoxContainer = %Actions
@onready var check: Button = %Check
@onready var close: Button = %Close
@onready var deadline: Timer = %Deadline

# --- State ---

var _view: VpnView
var _request_id: String
var _session: String
var _result: VpnAvailability
var _check_error: String

# --- Lifecycle ---

func _ready() -> void:
	for row: CheckValue in rows:
		row.add_to_grid(results_grid)
	close.pressed.connect(close_dialog.bind({}))
	check.pressed.connect(_on_check_pressed)
	deadline.timeout.connect(_finish_with_error.bind("Служба не вернула результат проверки."))
	SB.vpn_state_changed.connect(_present)
	SB.availability_check_rejected.connect(_on_check_rejected)
	get_viewport().size_changed.connect(_on_viewport_resized)
	_on_viewport_resized()

# --- Handlers ---

func _on_viewport_resized() -> void:
	actions.vertical = Constants.density_for_width(get_viewport_rect().size.x) == Constants.UiDensity.COMPACT


func _on_check_pressed() -> void:
	if check.disabled:
		return
	_session = _view.snapshot.session_id
	_request_id = Crypto.new().generate_random_bytes(16).hex_encode()
	_result = null
	_check_error = ""
	deadline.start()
	_present(_view)
	SB.availability_check_requested.emit(_request_id)


func _on_check_rejected(request_id: String, message: String) -> void:
	if not _request_id.is_empty() and request_id == _request_id:
		_finish_with_error(message if not message.is_empty() else "Не удалось запустить проверку.")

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
	if not connected or view.snapshot.session_id != _session:
		_stop_check()
		_result = null
		_check_error = ""
	elif not _request_id.is_empty() and availability != null and availability.request_id == _request_id:
		_result = availability
		_stop_check()
	var checking: bool = not _request_id.is_empty()
	var waiting_text: String = "Не проверено" if _check_error.is_empty() else "Не удалось проверить"
	vps.present_download(_result.vps if _result != null else null, waiting_text, checking, _check_error)
	youtube.present_download(_result.youtube if _result != null else null, waiting_text, checking, _check_error)
	discord.present_download(_result.discord if _result != null else null, waiting_text, checking, _check_error)
	var list_text: String = _list_result(_result.list_status) if _result != null else waiting_text
	var list_tone: Constants.AlertKind = Constants.AlertKind.INFO
	if _result != null:
		list_tone = Constants.AlertKind.SUCCESS if _result.list_status == "not_listed" else Constants.AlertKind.ERROR
	elif not _check_error.is_empty():
		list_tone = Constants.AlertKind.ERROR
	scanner.present(list_text, checking, _check_error, list_tone)
	check.disabled = not connected or checking


func _list_result(status: String) -> String:
	match status:
		"listed":
			return "Найден в списках"
		"not_listed":
			return "В списках не найден"
		_:
			return "Не удалось проверить"


func _finish_with_error(message: String) -> void:
	_stop_check()
	_check_error = message
	_present(_view)


func _stop_check() -> void:
	deadline.stop()
	_request_id = ""
