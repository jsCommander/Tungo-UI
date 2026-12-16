class_name AppRoutingSettings extends RefCounted

# --- State ---

var revision: int = 1
var ru_preset: bool = true
var ip_route_preset: bool = true
var bypass_packages: Array[String] = []
var vpn_packages: Array[String] = []

# --- Public ---

static func from_wire(data: Dictionary) -> AppRoutingSettings:
	var result: AppRoutingSettings = AppRoutingSettings.new()
	result.revision = int(data["revision"])
	result.ru_preset = bool(data["ru_preset"])
	result.ip_route_preset = bool(data.get("ip_route_preset", result.ip_route_preset))
	result.bypass_packages.assign(data["bypass_packages"])
	result.vpn_packages.assign(data["vpn_packages"])
	return result


func to_wire() -> Dictionary:
	return {
		"revision": revision,
		"ru_preset": ru_preset,
		"ip_route_preset": ip_route_preset,
		"bypass_packages": Array(bypass_packages),
		"vpn_packages": Array(vpn_packages),
	}


func copy() -> AppRoutingSettings:
	return from_wire(to_wire())


func bypasses(package_id: String, in_preset: bool) -> bool:
	return not vpn_packages.has(package_id) and (bypass_packages.has(package_id) or (ru_preset and in_preset))


func set_personal(package_id: String, chosen: bool) -> void:
	bypass_packages.erase(package_id)
	vpn_packages.erase(package_id)
	if chosen:
		bypass_packages.append(package_id)
