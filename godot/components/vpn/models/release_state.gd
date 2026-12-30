class_name ReleaseState extends RefCounted

# --- State ---

var phase: String
var version: String
var size: float
var downloaded: float
var notes_ru: String
var notes_en: String
var path: String
var error_code: int

# --- Public ---

static func from_wire(data: Dictionary) -> ReleaseState:
	if not data.get("phase") is String or not data.get("version", "") is String:
		return null
	for field: String in ["notes_ru", "notes_en", "path"]:
		if not data.get(field, "") is String:
			return null
	for field: String in ["size", "downloaded"]:
		var value: Variant = data.get(field, 0)
		if not (value is int or value is float) or not is_finite(value):
			return null
	var result: ReleaseState = ReleaseState.new()
	result.phase = data.phase
	result.version = data.get("version", "")
	result.size = float(data.get("size", 0))
	result.downloaded = float(data.get("downloaded", 0))
	result.notes_ru = data.get("notes_ru", "")
	result.notes_en = data.get("notes_en", "")
	result.path = data.get("path", "")
	if data.get("error") is Dictionary:
		result.error_code = VpnError.read_code(data.error.get("code"), Constants.ErrorCode.NONE)
	return result
