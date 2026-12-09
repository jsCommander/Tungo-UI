class_name LogFilter extends RefCounted

# --- Public ---

static func select(entries: Array[VpnLogEntry], search: String, source: String = "") -> Array[VpnLogEntry]:
	var query: String = search.to_lower()
	var result: Array[VpnLogEntry] = []
	for entry: VpnLogEntry in entries:
		if not query.is_empty() and not entry.line().to_lower().contains(query):
			continue
		if not source.is_empty() and Constants.LOG_SOURCES[entry.source] != source:
			continue
		result.append(entry)
	result.sort_custom(func(a: VpnLogEntry, b: VpnLogEntry) -> bool: return a.time < b.time)
	return result
