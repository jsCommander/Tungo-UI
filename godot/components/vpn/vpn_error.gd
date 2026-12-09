class_name VpnError extends Resource

# --- Exports ---

@export var code: String
@export var message: String

# --- Public ---

static func from_wire(data: Dictionary) -> VpnError:
	var result: VpnError = VpnError.new()
	result.code = data["code"]
	result.message = data["message"]
	return result
