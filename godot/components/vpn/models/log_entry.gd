class_name VpnLogEntry extends RefCounted

# --- State ---

var time: String = ""
var id: int = 0
var level: String = "INFO"
var source: Constants.LogSource = Constants.LogSource.SERVICE
var component: String = ""
var message: String = ""
var profile_name: String = ""
var session_id: String = ""
var client_id: String = ""
var event_code: String = ""
var submitted: bool = false

# --- Public ---

static func from_wire(data: Dictionary) -> VpnLogEntry:
	var entry: VpnLogEntry = VpnLogEntry.new()
	entry.id = int(data.get("id", 0))
	entry.time = data["time"]
	entry.level = str(data["level"]).to_upper()
	var source_index: int = Constants.LOG_SOURCES.find(str(data.get("source", "SERVICE")))
	entry.source = source_index as Constants.LogSource if source_index >= 0 else Constants.LogSource.SERVICE
	entry.component = str(data.get("component", ""))
	entry.message = data["message"]
	entry.profile_name = str(data.get("profile_name", ""))
	entry.session_id = str(data.get("session_id", ""))
	entry.client_id = str(data.get("client_id", ""))
	return entry


static func local(origin: Constants.LogSource, severity: String, part: String, text: String) -> VpnLogEntry:
	var entry: VpnLogEntry = VpnLogEntry.new()
	var now: float = Time.get_unix_time_from_system()
	entry.time = Time.get_datetime_string_from_unix_time(int(now)) + ".%03dZ" % int(fmod(now, 1.0) * 1000.0)
	entry.source = origin
	entry.level = severity
	entry.component = part
	entry.message = text
	return entry


func line() -> String:
	var context: String = Constants.LOG_SOURCES[source]
	if not component.is_empty():
		context += "/" + component
	if not profile_name.is_empty():
		context += " · " + profile_name
	if not session_id.is_empty():
		context += " · сеанс " + session_id.left(8)
	# A record is always one visible line; untrusted names cannot forge origins.
	return "%s  %s  [%s] %s" % [time, level, context.replace("\n", " ").replace("\r", " "), message.replace("\n", " ").replace("\r", " ")]
