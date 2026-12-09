class_name ProfileInfo extends Resource

# --- Exports ---

@export var id: String
@export var name: String
@export var endpoint: String
@export var transport: Constants.Transport = Constants.Transport.WSS

# --- Public ---

static func from_wire(data: Dictionary) -> ProfileInfo:
	var result: ProfileInfo = ProfileInfo.new()
	result.id = data["id"]
	result.name = data["name"]
	result.endpoint = data["endpoint"]
	return result
