//go:build linux && !android

package linux

import (
	"context"
	"time"

	"github.com/godbus/dbus/v5"
	"tungo-app/platforms/internal/monitor"
	"tungo-app/vpn-backend/services/vpnconnection"
)

const (
	networkManager = "org.freedesktop.NetworkManager"
	loginManager   = "org.freedesktop.login1.Manager"
)

func (Runner) WatchPlatformEvents(ctx context.Context) <-chan vpnconnection.PlatformEvent {
	out := make(chan vpnconnection.PlatformEvent)
	go func() {
		defer close(out)
		bus, err := dbus.ConnectSystemBus()
		if err != nil {
			return
		}
		defer bus.Close()
		signals := make(chan *dbus.Signal, 16)
		bus.Signal(signals)
		power := bus.AddMatchSignalContext(ctx, dbus.WithMatchSender("org.freedesktop.login1"),
			dbus.WithMatchInterface(loginManager), dbus.WithMatchMember("PrepareForSleep")) == nil
		network := bus.AddMatchSignalContext(ctx, dbus.WithMatchSender(networkManager),
			dbus.WithMatchObjectPath("/org/freedesktop/NetworkManager"),
			dbus.WithMatchMember("PropertiesChanged"), dbus.WithMatchArg(0, networkManager)) == nil
		if !network && !power {
			return
		}
		var detector monitor.NetworkDetector
		send := func(event vpnconnection.PlatformEvent) {
			if event == 0 {
				return
			}
			select {
			case out <- event:
			case <-ctx.Done():
			case <-bus.Context().Done():
			}
		}
		refreshNetwork := func() {
			if network {
				send(detector.Observe(linuxNetwork(ctx, bus)))
			}
		}
		if network {
			refreshNetwork()
		} else {
			send(vpnconnection.NetworkStatusUnknown)
		}
		for {
			select {
			case <-ctx.Done():
				return
			case <-bus.Context().Done():
				return
			case sig := <-signals:
				if sig == nil {
					return
				}
				if sig.Name == loginManager+".PrepareForSleep" && len(sig.Body) == 1 {
					suspending, valid := sig.Body[0].(bool)
					if !valid {
						continue
					}
					if suspending {
						send(vpnconnection.DeviceGoingToSleep)
					} else {
						refreshNetwork()
						send(vpnconnection.DeviceWokeUp)
					}
				} else {
					refreshNetwork()
				}
			}
		}
	}()
	return out
}

func linuxNetwork(ctx context.Context, bus *dbus.Conn) (string, bool) {
	ctx, cancel := context.WithTimeout(ctx, 2*time.Second)
	defer cancel()
	obj := bus.Object(networkManager, "/org/freedesktop/NetworkManager")
	var props map[string]dbus.Variant
	if obj.CallWithContext(ctx, "org.freedesktop.DBus.Properties.GetAll", 0, networkManager).Store(&props) != nil {
		return "", false
	}
	path, _ := props["PrimaryConnection"].Value().(dbus.ObjectPath)
	if path != "" && path != "/" {
		return string(path), false
	}
	state, _ := props["State"].Value().(uint32)
	return "", state == 10 || state == 20 || state == 30 || state == 40
}
