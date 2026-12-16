class_name KitDemoHome extends KitHome

# --- Constants ---

const TRANSFER_BYTES: Array[int] = [65536, 65536, 16384]

# --- Signals ---

signal profile_lock_changed(locked: bool)
signal demo_event(message: String)

# --- State ---

var fail_next_connection: bool = false
var probe_clock: Timer = Timer.new()
var _view: VpnView = VpnView.new()
var _started_at: int
var _probe_sample: int = 0
var _transfer_interrupted: bool = false

# --- Lifecycle ---

func _ready() -> void:
	super._ready()
	scope.animate_demo_trace = true
	_view.received = true
	_view.synchronized = true
	_view.profiles.append(ProfileInfo.new())
	_view.snapshot.state = Constants.ConnectionState.CONNECTED
	_started_at = Time.get_ticks_msec() - 758000
	power_requested.connect(_on_power_requested)
	add_child(probe_clock)
	probe_clock.wait_time = 300.0
	probe_clock.timeout.connect(_refresh_endpoints)
	probe_clock.start()
	var session_clock: Timer = Timer.new()
	add_child(session_clock)
	session_clock.timeout.connect(_refresh_readouts)
	session_clock.start()
	_refresh_endpoints()


# --- Handlers ---

func _on_power_requested() -> void:
	var connecting: bool = not _view.snapshot.is_active()
	_view.snapshot.state = Constants.ConnectionState.CONNECTING if connecting else Constants.ConnectionState.DISCONNECTING
	probe_clock.stop()
	_refresh_readouts()
	power.disabled = true
	profile_lock_changed.emit(true)
	await get_tree().create_timer(0.38).timeout
	if connecting and fail_next_connection:
		fail_next_connection = false
		_view.snapshot.state = Constants.ConnectionState.ERROR
		demo_event.emit("Ошибка подключения VPN")
	elif connecting:
		_view.snapshot.state = Constants.ConnectionState.CONNECTED
		_started_at = Time.get_ticks_msec()
		_probe_sample = 0
		_transfer_interrupted = false
		probe_clock.start()
		_refresh_endpoints()
		demo_event.emit("VPN подключён")
	else:
		_view.snapshot.state = Constants.ConnectionState.DISCONNECTED
		demo_event.emit("VPN отключён")
	_refresh_readouts()
	profile_lock_changed.emit(_view.snapshot.is_active())


# --- Private ---

func _refresh_endpoints() -> void:
	var received: int = TRANSFER_BYTES[_probe_sample]
	var interrupted: bool = received < 65536
	_view.snapshot.availability = VpnAvailability.from_wire({
		"vps": {"state": "interrupted" if interrupted else "ok", "received_bytes": received, "expected_bytes": 65536},
	})
	_probe_sample = (_probe_sample + 1) % TRANSFER_BYTES.size()
	if interrupted != _transfer_interrupted:
		demo_event.emit("Контрольная загрузка прервалась" if interrupted else "Контрольная загрузка завершена")
	_transfer_interrupted = interrupted
	_refresh_readouts()


func _refresh_readouts() -> void:
	var stats: ConnectionStats = _view.snapshot.stats
	stats.elapsed_seconds = (Time.get_ticks_msec() - _started_at) / 1000.0
	stats.rx_bytes_per_second = 2516582
	stats.tx_bytes_per_second = 319488
	stats.rx_bytes = int(stats.rx_bytes_per_second * stats.elapsed_seconds)
	stats.tx_bytes = int(stats.tx_bytes_per_second * stats.elapsed_seconds)
	present(_view)
	if _view.snapshot.state == Constants.ConnectionState.ERROR:
		connection_status.text = "Ошибка"
	elif _view.snapshot.state == Constants.ConnectionState.DISCONNECTED:
		connection_status.text = "Неактивно"
