class_name VpnFormat extends RefCounted

# --- Public ---

static func bytes(value: int) -> String:
	if value < 1024:
		return "%d Б" % value
	if value < 1048576:
		return "%.1f КиБ" % (value / 1024.0)
	if value < 1073741824:
		return "%.1f МиБ" % (value / 1048576.0)
	return "%.2f ГиБ" % (value / 1073741824.0)


static func duration(seconds: float) -> String:
	var total: int = int(seconds)
	return "%02d:%02d:%02d" % [total / 3600, (total / 60) % 60, total % 60]
