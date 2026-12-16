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


func server_host() -> String:
	var address: String = endpoint.trim_prefix("wss://").get_slice("/", 0)
	if address.begins_with("["):
		return address.get_slice("]", 0).trim_prefix("[")
	return address.get_slice(":", 0)
