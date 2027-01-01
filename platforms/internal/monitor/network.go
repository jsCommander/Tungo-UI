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
	logEvent(ctx, level, "", message)
}

func logEvent(ctx context.Context, level, origin, message string) {
	if ctx.Err() == nil {
		entry := journal.PlatformEntry(level, strings.ToUpper(journal.PlatformName()), message)
		entry.Origin = origin
		journal.ForwardSessionLog(ctx, entry)
	}
}

// Power observations never stop Core's resume watcher.
func LogPower(ctx context.Context, trigger string) {
	logEvent(ctx, "info", "platform_monitor.power", "System power notification · trigger="+trigger+" · action=observe_only")
}

// Record availability independently of the selected route.
const Available = "available"

// Report records the native observation even if no backend event is needed.
func (d *NetworkDetector) Report(ctx context.Context, source, id string, offline bool, detail string) vpnconnection.PlatformEvent {
	event := d.Observe(id, offline)
	status, level := "available", "info"
	if offline {
		status = "unavailable"
	} else if id == "" {
		status, level = "unknown", "warn"
	}
	logEvent(ctx, level, "platform_monitor.network", fmt.Sprintf("trigger=%s · %s · network=%s · action=observe_only", source, detail, status))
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
	d.initialized, d.networkID, d.unavailable = true, networkID, unavailable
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
