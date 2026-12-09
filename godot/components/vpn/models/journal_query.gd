class_name JournalQuery extends RefCounted

# --- State ---

var search: String = ""
var source: String = ""
var before_id: int = 0
var limit: int = 500

# --- Public ---

func to_wire() -> Dictionary:
	return {"search": search, "source": source, "before_id": before_id, "limit": limit}


static func from_wire(data: Dictionary) -> JournalQuery:
	var result: JournalQuery = JournalQuery.new()
	result.search = str(data.get("search", ""))
	result.source = str(data.get("source", ""))
	result.before_id = int(data.get("before_id", 0))
	result.limit = int(data.get("limit", 500))
	return result
