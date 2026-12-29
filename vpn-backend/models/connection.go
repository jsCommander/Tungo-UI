package models

type VPNConnectionState string

const (
	Disconnected           VPNConnectionState = "disconnected"
	Connecting             VPNConnectionState = "connecting"
	Connected              VPNConnectionState = "connected"
	Reconnecting           VPNConnectionState = "reconnecting"
	Restarting             VPNConnectionState = "restarting"
	WaitingForNetwork      VPNConnectionState = "waiting_for_network"
	WaitingForDeviceWakeUp VPNConnectionState = "waiting_for_device_wake_up"
	Disconnecting          VPNConnectionState = "disconnecting"
	ConnectionError        VPNConnectionState = "error"
)

type VPNConnectionStats struct {
	RXBytes       uint64  `json:"rx_bytes"`
	TXBytes       uint64  `json:"tx_bytes"`
	RXRate        uint64  `json:"rx_bytes_per_second"`
	TXRate        uint64  `json:"tx_bytes_per_second"`
	Elapsed       float64 `json:"elapsed_seconds"`
	Interruptions uint64  `json:"interruptions"`
}

type VPNProbeState string

const (
	ProbeOK          VPNProbeState = "ok"
	ProbeTimeout     VPNProbeState = "timeout"
	ProbeUnreachable VPNProbeState = "unreachable"
	ProbeUnexpected  VPNProbeState = "unexpected_response"
	ProbeUnavailable VPNProbeState = "unavailable"
	ProbeInterrupted VPNProbeState = "interrupted"
)

type VPNTransferProbe struct {
	State         VPNProbeState `json:"state"`
	ReceivedBytes int64         `json:"received_bytes"`
	ExpectedBytes int64         `json:"expected_bytes"`
}

type VPNAvailability struct {
	YouTube         VPNTransferProbe `json:"youtube"`
	Discord         VPNTransferProbe `json:"discord"`
	ManualCheckedAt string           `json:"manual_checked_at,omitempty"`
	RequestID       string           `json:"request_id,omitempty"`
	ListStatus      string           `json:"list_status,omitempty"`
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
