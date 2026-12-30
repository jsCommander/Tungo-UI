class_name ConnectionStats extends RefCounted

# --- State ---

var rx_bytes: int = 0
var tx_bytes: int = 0
var rx_bytes_per_second: int = 0
var tx_bytes_per_second: int = 0
var elapsed_seconds: float = 0.0
var interruptions: int = -1

# --- Public ---

static func from_wire(data: Dictionary) -> ConnectionStats:
	var result: ConnectionStats = ConnectionStats.new()
	result.rx_bytes = int(data["rx_bytes"])
	result.tx_bytes = int(data["tx_bytes"])
	result.rx_bytes_per_second = int(data["rx_bytes_per_second"])
	result.tx_bytes_per_second = int(data["tx_bytes_per_second"])
	result.elapsed_seconds = float(data["elapsed_seconds"])
	result.interruptions = int(data.get("interruptions", -1))
	return result
