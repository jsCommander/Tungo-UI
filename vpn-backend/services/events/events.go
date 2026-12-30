// Package events owns the typed event contract and local subscriptions.
package events

import (
	"context"

	"tungo-app/vpn-backend/models"
)

type Traffic struct {
	SessionID string `json:"session_id"`
	models.VPNConnectionStats
}

// Download deliberately excludes the installer path and release notes.
type Download struct {
	Phase      string            `json:"phase"`
	Version    string            `json:"version,omitempty"`
	Size       int64             `json:"size,omitempty"`
	Downloaded int64             `json:"downloaded,omitempty"`
	Error      *models.ErrorCode `json:"error,omitempty"`
}

type Bus struct {
	subscriptions
	Profiles   Topic[[]models.VPNProfileSummary]
	Settings   Topic[models.AppSettings]
	Routing    Topic[models.AppRoutingView]
	Journal    Topic[models.JournalStatus]
	Reports    Topic[*models.ReportCounts]
	Connection Topic[models.AppConnectionView]
	Download   Topic[Download]
	Traffic    Topic[Traffic]
}

// Registration order is the initial subscription order. Connection completes
// initialization; it already includes traffic for the current session.
func New(ctx context.Context, instanceID string) *Bus {
	b := &Bus{subscriptions: newSubscriptions(ctx)}
	register(b, &b.Profiles, "profiles")
	register(b, &b.Settings, "settings")
	register(b, &b.Routing, "routing")
	register(b, &b.Journal, "journal")
	register(b, &b.Reports, "reports")
	register(b, &b.Connection, "connection")
	b.Connection.instanceID = instanceID
	register(b, &b.Download, "download")
	register(b, &b.Traffic, "traffic")
	// Each topic can occupy at most one slot, even before Run starts.
	b.changes = make(chan source, len(b.sources))
	return b
}

// Only the encoder handles heterogeneous payloads. Publishers use Topic[T].
type message struct {
	Name       string            `json:"event"`
	Data       any               `json:"data"`
	InstanceID string            `json:"instance_id,omitempty"`
	Error      *models.ErrorCode `json:"error,omitempty"`
}

func startup(stage string, failure *models.ErrorCode) message {
	return message{Name: "startup", Data: stage, Error: failure}
}

func (b *Bus) Startup(stage string, failure *models.ErrorCode) {
	select {
	case b.start <- startup(stage, failure):
	case <-b.ctx.Done():
	}
}

func readFailure() message {
	return message{Name: "error", Data: models.PublicErrorCode("storage")}
}
