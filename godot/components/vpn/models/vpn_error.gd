class_name VpnError extends Resource

# --- Exports ---

@export var code: int

# --- Public ---

static func from_wire(data: Dictionary, fallback: int = Constants.ErrorCode.REQUEST_REJECTED) -> VpnError:
	var result: VpnError = VpnError.new()
	result.code = read_code(data.get("code"), fallback)
	return result


static func read_code(value: Variant, fallback: int) -> int:
	if (value is int or value is float) and value >= 100 and value <= 999 and int(value) == value:
		return int(value)
	return fallback
