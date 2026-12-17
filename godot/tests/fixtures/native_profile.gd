extends RefCounted

# --- Constants ---

# Public RFC 7748 vectors, never a usable user/server identity.
const PRIVATE_VECTOR: String = "77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a"
const PUBLIC_VECTOR: String = "8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a"

# --- Public ---

static func content(udp: bool = false) -> String:
	var profile: Dictionary = {
		"ClientID": 1,
		"Protocol": "UDP" if udp else "WSS",
		"ClientPrivateKey": Marshalls.raw_to_base64(PRIVATE_VECTOR.hex_decode()),
		"ClientPublicKey": Marshalls.raw_to_base64(PUBLIC_VECTOR.hex_decode()),
		"X25519PublicKey": Marshalls.raw_to_base64(PUBLIC_VECTOR.hex_decode()),
	}
	profile["UDPSettings" if udp else "WSSettings"] = {
		"TunName": "tun0", "Server": {"Domain": "example.invalid"},
		"Port": 9090 if udp else 443, "IPv4Subnet": "10.42.0.0/24", "DialTimeout": "5s",
	}
	return JSON.stringify(profile)
