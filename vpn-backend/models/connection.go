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

type VPNProbeState string

const (
	ProbeOK          VPNProbeState = "ok"
	ProbeTimeout     VPNProbeState = "timeout"
	ProbeUnreachable VPNProbeState = "unreachable"
	ProbeUnexpected  VPNProbeState = "unexpected_response"
	ProbeUnavailable VPNProbeState = "unavailable"
)

type VPNEndpointProbe struct {
	State     VPNProbeState `json:"state"`
	LatencyMS int64         `json:"latency_ms"`
}

type VPNAvailability struct {
	CheckedAt string           `json:"checked_at"`
	PublicIP  string           `json:"public_ip"`
	YouTube   VPNEndpointProbe `json:"youtube"`
	Discord   VPNEndpointProbe `json:"discord"`
	Attempts  int              `json:"endpoint_attempts"`
	Timeouts  int              `json:"endpoint_timeouts"`
}

type VPNConnectionSnapshot struct {
	State        VPNConnectionState `json:"state"`
	SessionID    string             `json:"session_id"`
	ProfileID    string             `json:"active_profile_id"`
	Addresses    []string           `json:"tunnel_addresses"`
	Stats        VPNConnectionStats `json:"stats"`
	Error        *AppError          `json:"last_error"`
	Availability *VPNAvailability   `json:"availability,omitempty"`
}
