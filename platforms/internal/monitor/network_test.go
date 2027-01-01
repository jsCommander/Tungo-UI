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
		{Available, false, vpnconnection.NetworkInitiallyAvailable},
		{Available, false, 0},
		{"", true, vpnconnection.NetworkBecameUnavailable},
		{"", true, 0},
		{"wifi", false, vpnconnection.NetworkBecameAvailable},
		{"mobile", false, vpnconnection.ActiveNetworkChanged},
		{"", false, vpnconnection.NetworkStatusUnknown},
		{"", false, 0},
	} {
		if got := detector.Report(t.Context(), "network", tc.id, tc.unavailable, ""); got != tc.want {
			t.Fatalf("network event = %v, want %v", got, tc.want)
		}
	}
}
