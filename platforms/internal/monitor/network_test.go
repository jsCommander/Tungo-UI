package monitor

import (
	"testing"

	"tungo-app/vpn-backend/services/vpnconnection"
)

func TestNetworkDetectorReportsOnlyTransitions(t *testing.T) {
	var detector NetworkDetector
	for _, tc := range []struct {
		id          string
		unavailable bool
		want        vpnconnection.PlatformEvent
	}{
		{"wifi", false, vpnconnection.NetworkInitiallyAvailable},
		{"wifi", false, 0},
		{"mobile", false, vpnconnection.ActiveNetworkChanged},
		{"", true, vpnconnection.NetworkBecameUnavailable},
		{"", true, 0},
		{"wifi", false, vpnconnection.NetworkBecameAvailable},
		{"", false, vpnconnection.NetworkStatusUnknown},
		{"", false, 0},
	} {
		if got := detector.Observe(tc.id, tc.unavailable); got != tc.want {
			t.Fatalf("network event = %v, want %v", got, tc.want)
		}
	}
}
