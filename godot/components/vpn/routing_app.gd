class_name RoutingApp extends RefCounted

# --- State ---

var package_id: String = ""
var name: String = ""
var category: String = ""
var installed: bool = false
var launchable: bool = false
var system: bool = false
var icon: Texture2D

# --- Public ---

static func from_wire(data: Dictionary, is_installed: bool = false) -> RoutingApp:
	var result: RoutingApp = RoutingApp.new()
	result.package_id = String(data["package_id"])
	result.name = String(data["name"])
	result.category = String(data.get("category", ""))
	result.installed = is_installed
	result.launchable = bool(data.get("launchable", false))
	result.system = bool(data.get("system", false))
	var encoded: String = String(data.get("icon", ""))
	if not encoded.is_empty():
		var image: Image = Image.new()
		if image.load_png_from_buffer(Marshalls.base64_to_raw(encoded)) == OK:
			result.icon = ImageTexture.create_from_image(image)
	return result
