//go:build linux && !android

package linux

import "testing"

func TestNetworkManagerOnlyDisconnectedConfirmsLoss(t *testing.T) {
	for _, state := range []uint32{0, 10, 20, 30, 40, 50, 60, 70} {
		id, offline, detail := networkState(state)
		if offline != (state == 20) || (id != "") != (state >= 50) {
			t.Fatalf("unexpected NetworkManager observation: %s", detail)
		}
	}
}
