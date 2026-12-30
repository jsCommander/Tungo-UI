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

static func period_parameters(selection: Constants.JournalExportPeriod) -> String:
	if selection == Constants.JournalExportPeriod.APP_START:
		return "from=" + VpnControl.app_started_at.uri_encode()
	return "period=" + Constants.JOURNAL_EXPORT_PERIODS[selection]


func parameters() -> String:
	var filters: Dictionary = {
		"search": search, "component": component,
		"backend_run_id": backend_run_id, "session_id": session_id, "until": until,
		"before_id": str(before_id), "limit": str(limit),
	}
	if period != Constants.JournalExportPeriod.APP_START:
		filters["from"] = from
	var parts: PackedStringArray = [period_parameters(period), "sources=" + ",".join(sources).uri_encode(), "levels=" + ",".join(levels).uri_encode()]
	for key: String in filters:
		if not String(filters[key]).is_empty():
			parts.append(key + "=" + String(filters[key]).uri_encode())
	return "?" + "&".join(parts)
