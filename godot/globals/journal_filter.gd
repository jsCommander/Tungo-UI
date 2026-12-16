class_name JournalFilter extends RefCounted

# --- Public ---

static func select(entries: Array[JournalEntry], filters: JournalQuery) -> Array[JournalEntry]:
	var query: String = filters.search.to_lower()
	var result: Array[JournalEntry] = []
	for entry: JournalEntry in entries:
		if not query.is_empty() and not entry.line().to_lower().contains(query):
			continue
		if not filters.sources.has(Constants.JOURNAL_SOURCES[entry.source]) or not filters.levels.has(entry.level):
			continue
		result.append(entry)
	result.sort_custom(func(a: JournalEntry, b: JournalEntry) -> bool: return a.time < b.time)
	return result
