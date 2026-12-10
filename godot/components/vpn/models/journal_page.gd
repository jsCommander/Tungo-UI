class_name JournalPage extends RefCounted

# --- State ---

var entries: Array[JournalEntry] = []
var unsaved: Array[JournalEntry] = []
var query: JournalQuery = JournalQuery.new()
var next_before_id: int = 0
var has_more: bool = false

# --- Public ---

static func from_wire(data: Dictionary, requested: JournalQuery) -> JournalPage:
	var result: JournalPage = JournalPage.new()
	result.query = requested
	result.next_before_id = int(data["next_before_id"])
	result.has_more = bool(data["has_more"])
	for entry: Dictionary in data["entries"]:
		result.entries.append(JournalEntry.from_wire(entry))
	for entry: Dictionary in data.get("unsaved", []):
		result.unsaved.append(JournalEntry.from_wire(entry))
	return result
