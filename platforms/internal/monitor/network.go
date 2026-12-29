// Package monitor translates native observations into VPN platform events.
package monitor

import "tungo-app/vpn-backend/services/vpnconnection"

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
