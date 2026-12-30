//go:build darwin || (linux && !android) || windows

package vpnconnection

import (
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"os"
	"sync"
	"time"

	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
)

// TunnelEvent belongs to the application's privilege-boundary protocol,
// not the GUI WebSocket API or the public VPN library.
type TunnelEvent struct {
	Snapshot *models.VPNConnectionSnapshot `json:"snapshot,omitempty"`
	Log      *models.JournalEntry          `json:"log,omitempty"`
	Done     bool                          `json:"done,omitempty"`
	Error    *models.AppError              `json:"error,omitempty"`
}

// LostHelper reports only what the reader observed. EOF alone cannot tell
// whether the peer crashed, timed out or was stopped by the OS.
func LostHelper(err error) *models.AppError {
	reason := journal.ErrorMessage(err)
	var syntax *json.SyntaxError
	var mismatch *json.UnmarshalTypeError
	switch {
	case errors.As(err, &syntax):
		reason = fmt.Sprintf("invalid JSON at byte %d: %s", syntax.Offset, reason)
	case errors.As(err, &mismatch):
		reason = fmt.Sprintf("invalid event type at byte %d: %s", mismatch.Offset, reason)
	}
	return models.NewError("helper_lost", "Tunnel event read failed before cleanup confirmation: "+reason)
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
		if failed != nil {
			// This stream can no longer deliver diagnostics to the backend.
			kind := "snapshot"
			if event.Done {
				kind = "done"
			} else if event.Log != nil {
				kind = "log"
			}
			fmt.Fprintf(os.Stderr, "source=ipc.tunnel · Tunnel IPC write failed: event=%s reason=%s\n", kind, journal.ErrorMessage(failed))
		}
		return failed
	}
}
