package models

type VPNConnectionState string

const (
	Disconnected    VPNConnectionState = "disconnected"
	Connecting      VPNConnectionState = "connecting"
	Connected       VPNConnectionState = "connected"
	Reconnecting    VPNConnectionState = "reconnecting"
	Disconnecting   VPNConnectionState = "disconnecting"
	ConnectionError VPNConnectionState = "error"
)

type VPNConnectionStats struct {
	RXBytes uint64  `json:"rx_bytes"`
	TXBytes uint64  `json:"tx_bytes"`
	RXRate  uint64  `json:"rx_bytes_per_second"`
	TXRate  uint64  `json:"tx_bytes_per_second"`
	Elapsed float64 `json:"elapsed_seconds"`
}

type VPNConnectionSnapshot struct {
	State     VPNConnectionState `json:"state"`
	SessionID string             `json:"session_id"`
	ProfileID string             `json:"active_profile_id"`
	Addresses []string           `json:"tunnel_addresses"`
	Stats     VPNConnectionStats `json:"stats"`
	Error     *AppError          `json:"last_error"`
}
