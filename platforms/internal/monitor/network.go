// Package monitor translates native observations into VPN platform events.
package monitor

import (
	"context"
	"fmt"
	"strings"

	"tungo-app/vpn-backend/services/journal"
	"tungo-app/vpn-backend/services/vpnconnection"
)

// Log accepts only adapter-generated descriptions, never raw native payloads.
func Log(ctx context.Context, level, message string) {
	if ctx.Err() == nil {
		entry := journal.PlatformEntry(level, strings.ToUpper(journal.PlatformName()), message)
		journal.ForwardSessionLog(ctx, entry)
	}
}

// Report records the native observation even if no backend event is needed.
func (d *NetworkDetector) Report(ctx context.Context, source, id string, offline bool, detail string) vpnconnection.PlatformEvent {
	event := d.Observe(id, offline)
	status, level := "available", "info"
	if offline {
		status = "unavailable"
	} else if id == "" {
		status, level = "unknown", "warn"
	}
	action := "forward"
	if event == 0 {
		action = "unchanged"
	}
	Log(ctx, level, fmt.Sprintf("%s · %s · network=%s · action=%s", source, detail, status, action))
	return event
}

// NetworkDetector keeps network identifiers local to the platform adapter.
type NetworkDetector struct {
	initialized bool
	networkID   string
	unavailable bool
}

// Observe returns zero for repeated notifications. An empty identifier with
// no confirmed loss means the OS could not identify the underlying network.
func (d *NetworkDetector) Observe(networkID string, unavailable bool) vpnconnection.PlatformEvent {
	before := *d
	*d = NetworkDetector{initialized: true, networkID: networkID, unavailable: unavailable}
	switch {
	case before == *d:
		return 0
	case unavailable && !before.initialized:
		return vpnconnection.NetworkInitiallyUnavailable
	case unavailable:
		return vpnconnection.NetworkBecameUnavailable
	case networkID == "":
		return vpnconnection.NetworkStatusUnknown
	case !before.initialized:
		return vpnconnection.NetworkInitiallyAvailable
	case before.networkID == "":
		return vpnconnection.NetworkBecameAvailable
	default:
		return vpnconnection.ActiveNetworkChanged
	}
}
