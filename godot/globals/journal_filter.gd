class_name JournalFilter extends RefCounted

# --- Public ---

static func select(entries: Array[JournalEntry], search: String, source: String = "") -> Array[JournalEntry]:
	var query: String = search.to_lower()
	var result: Array[JournalEntry] = []
	for entry: JournalEntry in entries:
		if not query.is_empty() and not entry.line().to_lower().contains(query):
			continue
		if not source.is_empty() and Constants.JOURNAL_SOURCES[entry.source] != source:
			continue
		result.append(entry)
	result.sort_custom(func(a: JournalEntry, b: JournalEntry) -> bool: return a.time < b.time)
	return result
