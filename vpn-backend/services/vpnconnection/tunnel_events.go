//go:build darwin || (linux && !android) || windows

package vpnconnection

import (
	"encoding/json"
	"net"
	"sync"
	"time"

	"tungo-app/vpn-backend/models"
)

// TunnelEvent belongs to the application's privilege-boundary protocol,
// not the GUI WebSocket API or the public VPN library.
type TunnelEvent struct {
	Snapshot *models.VPNConnectionSnapshot `json:"snapshot,omitempty"`
	Log      *models.LogEntry              `json:"log,omitempty"`
	Done     bool                          `json:"done,omitempty"`
	Error    *models.AppError              `json:"error,omitempty"`
}

// Snapshot, core-log and final-cleanup events share one authenticated stream.
// Serialize writes so concurrent core goroutines cannot corrupt its framing.
func NewTunnelSender(conn net.Conn) func(TunnelEvent) error {
	var mu sync.Mutex
	encoder := json.NewEncoder(conn)
	var failed error
	return func(event TunnelEvent) error {
		mu.Lock()
		defer mu.Unlock()
		if failed != nil {
			return failed
		}
		_ = conn.SetWriteDeadline(time.Now().Add(2 * time.Second))
		failed = encoder.Encode(event)
		return failed
	}
}
