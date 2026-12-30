class_name JournalQuery extends RefCounted

# --- State ---

var search: String = ""
var sources: PackedStringArray = ["UI", "CORE", "SERVICE"]
var levels: PackedStringArray = ["INFO", "WARN", "ERROR"]
var component: String = ""
var backend_run_id: String = ""
var session_id: String = ""
var from: String = ""
var until: String = ""
var before_id: int = 0
var limit: int = 500
var period: Constants.JournalExportPeriod = Constants.JournalExportPeriod.APP_START

# --- Public ---

func matches(entry: JournalEntry, lower_search: String) -> bool:
	if not sources.has(entry.source) or not levels.has(entry.level):
		return false
	if lower_search.is_empty():
		return true
	var fields: PackedStringArray = [entry.time, entry.level, "[" + entry.source + "/" + entry.component + "]",
		entry.source, entry.component, entry.message, entry.profile_name, entry.session_id, entry.backend_run_id, entry.request_id]
	return " ".join(fields).to_lower().contains(lower_search) or ("source=" + entry.origin).contains(lower_search)


static func period_parameters(selection: Constants.JournalExportPeriod, started_at: String) -> String:
	if selection == Constants.JournalExportPeriod.APP_START:
		return "from=" + started_at.uri_encode()
	return "period=" + Constants.JOURNAL_EXPORT_PERIODS[selection]


func parameters(started_at: String) -> String:
	var filters: Dictionary = {
		"search": search, "component": component,
		"backend_run_id": backend_run_id, "session_id": session_id, "until": until,
		"before_id": str(before_id), "limit": str(limit),
	}
	if period != Constants.JournalExportPeriod.APP_START:
		filters["from"] = from
	var parts: PackedStringArray = [period_parameters(period, started_at), "sources=" + ",".join(sources).uri_encode(), "levels=" + ",".join(levels).uri_encode()]
	for key: String in filters:
		if not String(filters[key]).is_empty():
			parts.append(key + "=" + String(filters[key]).uri_encode())
	return "?" + "&".join(parts)
