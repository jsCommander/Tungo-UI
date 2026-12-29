//go:build linux && !android

package linux

import (
	"strings"
	"testing"

	"github.com/godbus/dbus/v5"
)

func TestNetworkManagerStateOverridesStalePrimary(t *testing.T) {
	const primary = dbus.ObjectPath("/private/connection")
	for _, state := range []uint32{10, 20, 30, 40, 50, 60, 70} {
		id, offline, detail := networkProperties(map[string]dbus.Variant{
			"PrimaryConnection": dbus.MakeVariant(primary),
			"State":             dbus.MakeVariant(state),
		})
		if offline != (state <= 40) || (id == "") != offline || strings.Contains(detail, string(primary)) {
			t.Fatalf("unexpected NetworkManager observation: %s", detail)
		}
	}
	if id, offline, _ := networkProperties(nil); id != "" || offline {
		t.Fatal("missing properties must be reported as unknown")
	}
}
