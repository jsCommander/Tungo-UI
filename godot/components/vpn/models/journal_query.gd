class_name JournalQuery extends RefCounted

# --- State ---

var search: String = ""
var source: String = ""
var level: String = ""
var component: String = ""
var backend_run_id: String = ""
var session_id: String = ""
var from: String = ""
var until: String = ""
var before_id: int = 0
var limit: int = 100

# --- Public ---

func parameters() -> String:
	var filters: Dictionary = {
		"search": search, "source": source, "level": level, "component": component,
		"backend_run_id": backend_run_id, "session_id": session_id, "from": from, "until": until,
		"before_id": str(before_id), "limit": str(limit),
	}
	var parts: PackedStringArray = []
	for key: String in filters:
		if not String(filters[key]).is_empty():
			parts.append(key + "=" + String(filters[key]).uri_encode())
	return "?" + "&".join(parts)
