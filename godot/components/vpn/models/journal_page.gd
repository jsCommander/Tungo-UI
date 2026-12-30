class_name JournalPage extends RefCounted

# --- State ---

var entries: Array[JournalEntry] = []
var unsaved: Array[JournalEntry] = []
var query: JournalQuery = JournalQuery.new()

# --- Public ---

static func from_wire(data: Dictionary, requested: JournalQuery) -> JournalPage:
	var result: JournalPage = JournalPage.new()
	result.query = requested
	if not _read_entries(data.get("entries"), result.entries) or not _read_entries(data.get("unsaved", []), result.unsaved):
		return null
	return result

# --- Private ---

static func _read_entries(items: Variant, target: Array[JournalEntry]) -> bool:
	if not items is Array:
		return false
	for entry: Variant in items:
		if not entry is Dictionary or not entry.get("time") is String or not entry.get("level") is String \
				or not entry.get("message") is String or not entry.get("source", "SERVICE") is String \
				or not entry.get("origin") is String or entry.origin.is_empty() \
				or typeof(entry.get("id", 0)) not in [TYPE_INT, TYPE_FLOAT]:
			return false
		target.append(JournalEntry.from_wire(entry))
	return true
