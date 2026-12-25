extends RefCounted

# --- Public ---

static func content(udp: bool = false) -> String:
	# Public test vector from Go crypto/mlkem with a 64-byte all-zero seed.
	var vector: String = FileAccess.get_file_as_string("res://tests/fixtures/mlkem1024_public.txt").strip_edges()
	var profile: Dictionary = {
		"ClientID": 1,
		"Protocol": "UDP" if udp else "WSS",
		"ClientMLKEMPrivateKey": Marshalls.raw_to_base64("00".repeat(64).hex_decode()),
		"ClientMLKEMPublicKey": vector,
		"ServerMLKEMPublicKey": vector,
		"PresharedKey": Marshalls.raw_to_base64("00".repeat(32).hex_decode()),
	}
	profile["UDPSettings" if udp else "WSSettings"] = {
		"TunName": "tun0", "Server": {"Domain": "example.invalid"},
		"Port": 9090 if udp else 443, "IPv4Subnet": "10.42.0.0/24", "DialTimeout": "5s",
	}
	return JSON.stringify(profile)
