class_name ProfileInfo extends RefCounted

# --- State ---

var id: String
var name: String
var endpoint: String
var invalid: bool = false
var transport: String = "wss"

# --- Public ---

static func from_wire(data: Dictionary) -> ProfileInfo:
	var result: ProfileInfo = ProfileInfo.new()
	result.id = data["id"]
	result.name = data["name"]
	result.endpoint = data["endpoint"]
	result.invalid = data.get("invalid", false)
	result.transport = data.get("transport", "")
	return result


func server_host() -> String:
	var address: String = endpoint.rsplit("://", true, 1)[-1].get_slice("/", 0)
	if address.begins_with("["):
		return address.get_slice("]", 0).trim_prefix("[")
	return address.get_slice(":", 0)
