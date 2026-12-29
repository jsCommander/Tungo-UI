//go:build darwin

package macos

import (
	"slices"
	"testing"

	"golang.org/x/net/route"
	"golang.org/x/sys/unix"
	"tungo-app/vpn-backend/services/vpnconnection"
)

func TestPowerNotifications(t *testing.T) {
	var acknowledged []uintptr
	id := powerID.Add(1)
	events := make(chan vpnconnection.PlatformEvent, 5)
	listeners.Store(id, &powerListener{
		service: 9, events: events, ctx: t.Context(),
		allow: func(service uint32, token uintptr) int32 {
			if service != 9 {
				t.Fatalf("service = %d", service)
			}
			acknowledged = append(acknowledged, token)
			return 0
		},
	})
	powerNotification(id, 0, canSystemSleep, 1)
	powerNotification(id, 0, systemWillSleep, 2)
	powerNotification(id, 0, systemHasPoweredOn, 3)
	listeners.Delete(id)
	powerNotification(id, 0, systemWillSleep, 4)
	if !slices.Equal(acknowledged, []uintptr{1, 2}) {
		t.Fatalf("acknowledged tokens = %v", acknowledged)
	}
	if len(events) != 2 || <-events != vpnconnection.DeviceGoingToSleep || <-events != vpnconnection.DeviceWokeUp {
		t.Fatal("expected a single sleep/wake pair")
	}
}

func TestDefaultRouteExcludesSplitRoutes(t *testing.T) {
	for _, tc := range []struct {
		dst, mask route.Addr
		want      bool
	}{
		{&route.Inet4Addr{}, nil, true},
		{&route.Inet6Addr{}, &route.Inet6Addr{}, true},
		{&route.Inet4Addr{}, &route.Inet4Addr{IP: [4]byte{128}}, false},
		{&route.Inet6Addr{}, &route.Inet6Addr{IP: [16]byte{128}}, false},
		{&route.Inet4Addr{IP: [4]byte{192, 0, 2, 1}}, nil, false},
	} {
		m := &route.RouteMessage{Addrs: []route.Addr{tc.dst, nil, tc.mask}}
		if isDefaultRoute(m) != tc.want {
			t.Fatalf("unexpected classification for %+v", tc)
		}
		m.Flags = unix.RTF_HOST
		if isDefaultRoute(m) {
			t.Fatal("host route treated as default")
		}
	}
}
