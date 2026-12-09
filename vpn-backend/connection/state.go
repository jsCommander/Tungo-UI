// Package connection manages the selected connection and its application state.
// The VPN itself is provided by the public tungo/vpn library.
package connection

import (
	"tungo-app/vpn-backend/failure"
	"tungo-app/vpn-backend/journal"
	"tungo-app/vpn-backend/routing"
	"tungo-app/vpn-backend/savedconfigs"
)

const Version = "0.3.0"

type Stats struct {
	RXBytes uint64  `json:"rx_bytes"`
	TXBytes uint64  `json:"tx_bytes"`
	RXRate  uint64  `json:"rx_bytes_per_second"`
	TXRate  uint64  `json:"tx_bytes_per_second"`
	Elapsed float64 `json:"elapsed_seconds"`
}

type Snapshot struct {
	State     string         `json:"state"`
	SessionID string         `json:"session_id"`
	ProfileID string         `json:"active_profile_id"`
	Addresses []string       `json:"tunnel_addresses"`
	Stats     Stats          `json:"stats"`
	Error     *failure.Error `json:"last_error"`
}

type View struct {
	Version  string              `json:"version"`
	Profiles []savedconfigs.Info `json:"profiles"`
	Snapshot Snapshot            `json:"snapshot"`
	Logs     []journal.Entry     `json:"logs"`
	Routing  routing.View        `json:"routing"`
}
