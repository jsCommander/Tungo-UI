//go:build linux && !android

package linux

import (
	"context"
	"fmt"
	"time"

	"github.com/godbus/dbus/v5"
	"tungo-app/platforms/internal/monitor"
	"tungo-app/vpn-backend/services/journal"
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
			monitor.Log(ctx, "warn", "System D-Bus connection failed · reason="+journal.ErrorMessage(err))
			return
		}
		defer bus.Close()
		signals := make(chan *dbus.Signal, 16)
		bus.Signal(signals)
		powerErr := bus.AddMatchSignalContext(ctx, dbus.WithMatchSender("org.freedesktop.login1"),
			dbus.WithMatchInterface(loginManager), dbus.WithMatchMember("PrepareForSleep"))
		networkErr := bus.AddMatchSignalContext(ctx, dbus.WithMatchSender(networkManager),
			dbus.WithMatchObjectPath("/org/freedesktop/NetworkManager"),
			dbus.WithMatchMember("PropertiesChanged"), dbus.WithMatchArg(0, networkManager))
		if powerErr != nil {
			monitor.Log(ctx, "warn", "logind PrepareForSleep subscription failed · reason="+journal.ErrorMessage(powerErr))
		}
		if networkErr != nil {
			monitor.Log(ctx, "warn", "NetworkManager subscription failed · reason="+journal.ErrorMessage(networkErr))
		}
		if networkErr != nil && powerErr != nil {
			return
		}
		monitor.Log(ctx, "info", fmt.Sprintf("D-Bus subscriptions · NetworkManager=%t · logind=%t", networkErr == nil, powerErr == nil))
		if err := bus.AddMatchSignalContext(ctx, dbus.WithMatchSender("org.freedesktop.DBus"),
			dbus.WithMatchInterface("org.freedesktop.DBus"), dbus.WithMatchMember("NameOwnerChanged"),
			dbus.WithMatchArg(0, networkManager)); err != nil {
			monitor.Log(ctx, "warn", "NetworkManager service tracking unavailable · reason="+journal.ErrorMessage(err))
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
		refreshNetwork := func(source string) {
			if networkErr == nil {
				id, offline, detail := linuxNetwork(ctx, bus)
				send(detector.Report(ctx, source, id, offline, detail))
			}
		}
		if networkErr == nil {
			refreshNetwork("NetworkManager initial snapshot")
		} else {
			send(vpnconnection.NetworkStatusUnknown)
		}
		if powerErr != nil {
			send(vpnconnection.PowerMonitorUnavailable)
		}
		for {
			select {
			case <-ctx.Done():
				return
			case <-bus.Context().Done():
				monitor.Log(ctx, "warn", "System D-Bus connection closed")
				return
			case sig := <-signals:
				if sig == nil {
					monitor.Log(ctx, "warn", "D-Bus signal channel closed")
					return
				}
				if sig.Name == loginManager+".PrepareForSleep" && len(sig.Body) == 1 {
					suspending, valid := sig.Body[0].(bool)
					if !valid {
						monitor.Log(ctx, "warn", "Invalid logind PrepareForSleep signal")
						continue
					}
					monitor.Log(ctx, "info", fmt.Sprintf("logind PrepareForSleep · suspending=%t", suspending))
					if suspending {
						send(vpnconnection.DeviceGoingToSleep)
					} else {
						refreshNetwork("NetworkManager wake snapshot")
						send(vpnconnection.DeviceWokeUp)
					}
				} else if sig.Name == "org.freedesktop.DBus.NameOwnerChanged" {
					refreshNetwork("NetworkManager service changed")
				} else if sig.Name == "org.freedesktop.DBus.Properties.PropertiesChanged" && len(sig.Body) >= 2 && networkErr == nil {
					props, _ := sig.Body[1].(map[string]dbus.Variant)
					// Preserve a reported loss even if GetAll already sees recovery.
					if state, ok := props["State"].Value().(uint32); ok && offlineState(state) {
						send(detector.Report(ctx, "NetworkManager PropertiesChanged", "", true, fmt.Sprintf("state=%d", state)))
					} else {
						refreshNetwork("NetworkManager PropertiesChanged")
					}
				}
			}
		}
	}()
	return out
}

func offlineState(state uint32) bool {
	return state == 10 || state == 20 || state == 30 || state == 40
}

func linuxNetwork(ctx context.Context, bus *dbus.Conn) (string, bool, string) {
	ctx, cancel := context.WithTimeout(ctx, 2*time.Second)
	defer cancel()
	obj := bus.Object(networkManager, "/org/freedesktop/NetworkManager")
	var props map[string]dbus.Variant
	if err := obj.CallWithContext(ctx, "org.freedesktop.DBus.Properties.GetAll", 0, networkManager).Store(&props); err != nil {
		return "", false, "GetAll failed · reason=" + journal.ErrorMessage(err)
	}
	return networkProperties(props)
}

func networkProperties(props map[string]dbus.Variant) (string, bool, string) {
	path, _ := props["PrimaryConnection"].Value().(dbus.ObjectPath)
	state, _ := props["State"].Value().(uint32)
	primary := path != "" && path != "/"
	detail := fmt.Sprintf("state=%d · primary=%t", state, primary)
	if offlineState(state) || !primary {
		return "", offlineState(state), detail
	}
	return string(path), false, detail
}
