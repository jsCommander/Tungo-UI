class_name JournalEntry extends RefCounted

# --- State ---

var time: String = ""
var id: int = 0
var level: String = "INFO"
var source: Constants.JournalSource = Constants.JournalSource.SERVICE
var component: String = ""
var message: String = ""
var profile_name: String = ""
var session_id: String = ""
var backend_run_id: String = ""
var request_id: String = ""
var client_id: String = ""
var event_code: String = ""
var event_detail: String = ""
var submitted: bool = false

# --- Public ---

static func from_wire(data: Dictionary) -> JournalEntry:
	var entry: JournalEntry = JournalEntry.new()
	entry.id = int(data.get("id", 0))
	entry.time = data["time"]
	entry.level = str(data["level"]).to_upper()
	var source_index: int = Constants.JOURNAL_SOURCES.find(str(data.get("source", "SERVICE")))
	entry.source = source_index as Constants.JournalSource if source_index >= 0 else Constants.JournalSource.SERVICE
	entry.component = str(data.get("component", ""))
	entry.message = data["message"]
	entry.profile_name = str(data.get("profile_name", ""))
	entry.session_id = str(data.get("session_id", ""))
	entry.backend_run_id = str(data.get("backend_run_id", ""))
	entry.request_id = str(data.get("request_id", ""))
	entry.client_id = str(data.get("client_id", ""))
	return entry


static func timestamp(now: float) -> String:
	return Time.get_datetime_string_from_unix_time(int(now)) + ".%03dZ" % int(fmod(now, 1.0) * 1000.0)


static func local(origin: Constants.JournalSource, severity: String, part: String, text: String) -> JournalEntry:
	var entry: JournalEntry = JournalEntry.new()
	entry.time = timestamp(Time.get_unix_time_from_system())
	entry.source = origin
	entry.level = severity
	entry.component = part
	entry.message = text
	return entry


func line() -> String:
	var context: String = Constants.JOURNAL_SOURCES[source]
	if source == Constants.JournalSource.SERVICE and component == "HTTP":
		context = component
	elif not component.is_empty():
		context += "/" + component
	if not profile_name.is_empty():
		context += " · " + profile_name
	if not backend_run_id.is_empty():
		context += " · run " + backend_run_id.left(8)
		if "@" in backend_run_id:
			context += "@" + backend_run_id.get_slice("@", 1)
	if not session_id.is_empty():
		context += " · session " + session_id.left(8)
	if not request_id.is_empty():
		context += " · request " + request_id
	var text: String = message
	if not (source == Constants.JournalSource.SERVICE and component in ["ANDROID", "PLATFORM"] and message.contains(" · source=platform_monitor")):
		var origin: String = Constants.JOURNAL_SOURCES[source].to_lower()
		if not component.is_empty():
			origin += "." + component.to_lower()
		text += " · source=" + origin
	return Log.format_line(time, level, context, text)
