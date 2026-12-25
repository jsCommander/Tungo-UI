class_name ProfileInfo extends Resource

# --- Exports ---

@export var id: String
@export var name: String
@export var endpoint: String
@export var invalid: bool = false
@export var transport: Constants.Transport = Constants.Transport.WSS

# --- Public ---

static func from_wire(data: Dictionary) -> ProfileInfo:
	var result: ProfileInfo = ProfileInfo.new()
	result.id = data["id"]
	result.name = data["name"]
	result.endpoint = data["endpoint"]
	result.invalid = data.get("invalid", false)
	match data.get("transport"):
		"wss":
			result.transport = Constants.Transport.WSS
		"udp":
			result.transport = Constants.Transport.UDP
		"tcp":
			result.transport = Constants.Transport.TCP
		_:
			result.transport = Constants.Transport.UNKNOWN
	return result


func server_host() -> String:
	var address: String = endpoint.rsplit("://", true, 1)[-1].get_slice("/", 0)
	if address.begins_with("["):
		return address.get_slice("]", 0).trim_prefix("[")
	return address.get_slice(":", 0)
