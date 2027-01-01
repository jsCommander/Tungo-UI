package vpnconnection

import (
	"context"

	"tungo-app/vpn-backend/services/journal"
)

type PlatformEvent uint8

const (
	DeviceGoingToSleep PlatformEvent = iota + 1
	DeviceWokeUp
	NetworkBecameUnavailable
	NetworkBecameAvailable
	ActiveNetworkChanged
	NetworkInitiallyAvailable
	NetworkInitiallyUnavailable
	NetworkStatusUnknown
	PowerMonitorUnavailable
)

type platformMonitor interface {
	WatchPlatformEvents(context.Context) <-chan PlatformEvent
}

// Platform observations are journal-only. This consumer has no access to the
// runner, the connection snapshot or the session's cancellation function.
func logPlatformEvents(ctx context.Context, monitor platformMonitor) {
	events := monitor.WatchPlatformEvents(ctx)
	for {
		select {
		case <-ctx.Done():
			return
		case event, open := <-events:
			if ctx.Err() != nil {
				return
			}
			level, origin := "info", "platform_monitor.network"
			var message, trigger string
			switch event {
			case DeviceGoingToSleep:
				origin, message, trigger = "platform_monitor.power", "Device going to sleep", "suspend"
			case DeviceWokeUp:
				origin, message, trigger = "platform_monitor.power", "Device woke up", "resume"
			case NetworkBecameUnavailable:
				message, trigger = "Network became unavailable", "network_lost"
			case NetworkBecameAvailable:
				message, trigger = "Network became available", "network_returned"
			case ActiveNetworkChanged:
				message, trigger = "Active network changed", "route_changed"
			case NetworkInitiallyAvailable:
				message, trigger = "Initial network status: available", "initial"
			case NetworkInitiallyUnavailable:
				message, trigger = "Initial network status: unavailable", "initial"
			case NetworkStatusUnknown:
				message, trigger = "Network status unknown", "network_unknown"
			case PowerMonitorUnavailable:
				level, origin = "warn", "platform_monitor.power"
				message, trigger = "System sleep and wake notifications unavailable", "monitor_unavailable"
			default:
				if open {
					continue
				}
				level, origin = "warn", "platform_monitor"
				message, trigger = "Platform event monitor unavailable", "monitor_closed"
			}
			entry := journal.PlatformEntry(level, "PLATFORM", message+" · trigger="+trigger+" · action=observe_only")
			entry.Origin = origin
			journal.ForwardSessionLog(ctx, entry)
			if !open {
				return
			}
		}
	}
}
