class_name BackendEvents extends RefCounted

# --- Constants ---

const INITIAL: Array[String] = ["profiles", "settings", "routing", "journal", "reports", "connection"]

# --- Signals ---

signal startup(stage: String, code: int)
signal failed(code: int)
signal ready(view: VpnView)
signal connection_changed(snapshot: ConnectionSnapshot, readiness_changed: bool)
signal profiles_changed(profiles: Array[ProfileInfo])
signal settings_changed(settings: ApplicationSettings)
signal traffic_changed(stats: ConnectionStats)
signal routing_changed(routing: AppRoutingView)
signal journal_changed
signal reports_changed
signal download_changed(download: ReleaseState)

# --- State ---

var _view: VpnView = VpnView.new()
var _index: int = 0

# --- Public ---

func receive(message: Dictionary) -> bool:
	var event: Variant = message.get("event")
	var data: Variant = message.get("data")
	var initial: bool = _index < INITIAL.size()
	if event == "error":
		failed.emit(_error_code(data, Constants.ErrorCode.CONTROL_UNAVAILABLE))
		return true
	if initial and event == "startup" and data is String and not data.is_empty():
		startup.emit(data, _error_code(message.get("error"), Constants.ErrorCode.CONTROL_START_FAILED))
		return true
	if initial and event != INITIAL[_index]:
		return false
	match event:
		"profiles" when data is Array:
			var items: Array[ProfileInfo] = []
			for item: Variant in data:
				if not item is Dictionary or not item.get("id") is String or not item.get("name") is String \
						or not item.get("endpoint") is String or not item.get("transport", "") is String or not item.get("invalid", false) is bool:
					return false
				items.append(ProfileInfo.from_wire(item))
			_view.profiles = items
			if not initial:
				profiles_changed.emit(items)
		"settings" when data is Dictionary:
			if not ApplicationSettings.valid(data):
				return false
			if initial:
				_view.settings = ApplicationSettings.from_wire(data)
			elif _view.confirm_settings(data):
				settings_changed.emit(_view.settings)
		"routing" when data is Dictionary:
			if not data.get("supported") is bool or not data.get("settings") is Dictionary \
					or not _number(data.settings.get("revision")) or not data.settings.get("ru_preset") is bool \
					or not data.settings.get("ip_route_preset", true) is bool \
					or (data.get("error") != null and not data.error is Dictionary):
				return false
			_view.routing = AppRoutingView.from_wire(data)
			if not initial:
				routing_changed.emit(_view.routing)
		"journal" when data is Dictionary:
			if not _number(data.get("revision")) or not _number(data.get("reset")):
				return false
			_view.journal_revision = int(data.revision)
			_view.journal_reset = int(data.reset)
			_view.journal_error = VpnError.from_wire(data.error, Constants.ErrorCode.JOURNAL_STORAGE) if data.get("error") is Dictionary else null
			if not initial:
				journal_changed.emit()
		"reports":
			if data != null and (not data is Dictionary or not _number(data.get("pending")) or not _number(data.get("delivered"))):
				return false
			_view.reports_pending = int(data.pending) if data != null else -1
			_view.reports_delivered = int(data.delivered) if data != null else -1
			if not initial:
				reports_changed.emit()
		"connection" when data is Dictionary:
			var instance: Variant = message.get("instance_id")
			if not instance is String or instance.is_empty() or (not initial and instance != _view.instance_id):
				return false
			if not data.get("state") is String or not data.get("session_id") is String or not data.get("active_profile_id") is String \
					or not _stats_valid(data.get("stats")) or (data.has("availability") and not _availability_valid(data.availability)) \
					or (data.get("last_error") != null and not data.last_error is Dictionary):
				return false
			var was_ready: bool = _view.synchronized
			_view.instance_id = instance
			_view.snapshot = ConnectionSnapshot.from_wire(data)
			_view.stage = ""
			if not initial:
				connection_changed.emit(_view.snapshot, was_ready != _view.synchronized)
		"traffic" when data is Dictionary:
			if not data.get("session_id") is String or not _stats_valid(data):
				return false
			if not data.session_id.is_empty() and data.session_id == _view.snapshot.session_id:
				_view.snapshot.stats = ConnectionStats.from_wire(data)
				traffic_changed.emit(_view.snapshot.stats)
		"download" when data is Dictionary:
			var download: ReleaseState = ReleaseState.from_wire(data)
			if download == null:
				return false
			download_changed.emit(download)
		_:
			return false
	if initial:
		_index += 1
		if _index == INITIAL.size():
			ready.emit(_view)
	return true

# --- Private ---

static func _number(value: Variant) -> bool:
	return (value is int or value is float) and value >= 0 and is_finite(value)


static func _stats_valid(data: Variant) -> bool:
	if not data is Dictionary:
		return false
	for field: String in ["rx_bytes", "tx_bytes", "rx_bytes_per_second", "tx_bytes_per_second", "elapsed_seconds"]:
		if not _number(data.get(field)):
			return false
	return _number(data.get("interruptions", 0))


static func _availability_valid(data: Variant) -> bool:
	if not data is Dictionary or not data.get("request_id", "") is String or not data.get("list_status", "") is String:
		return false
	for field: String in ["youtube", "discord"]:
		var probe: Variant = data.get(field)
		if not probe is Dictionary or not probe.get("state") is String \
				or not _number(probe.get("received_bytes", 0)) or not _number(probe.get("expected_bytes", 0)):
			return false
	return true


static func _error_code(data: Variant, fallback: int) -> int:
	return VpnError.read_code(data.get("code"), fallback) if data is Dictionary else fallback
