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
			dbus.WithMatchInterface(networkManager), dbus.WithMatchMember("StateChanged"))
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
			if networkErr != nil {
				send(vpnconnection.NetworkStatusUnknown)
				return
			}
			query, cancel := context.WithTimeout(ctx, 2*time.Second)
			defer cancel()
			obj := bus.Object(networkManager, "/org/freedesktop/NetworkManager")
			var state uint32
			if err := obj.CallWithContext(query, networkManager+".state", 0).Store(&state); err != nil {
				send(detector.Report(ctx, source, "", false, "state query failed · reason="+journal.ErrorMessage(err)))
				return
			}
			id, offline, detail := networkState(state)
			send(detector.Report(ctx, source, id, offline, detail))
		}
		refreshNetwork("NetworkManager initial snapshot")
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
					if suspending {
						monitor.LogPower(ctx, "logind_suspend")
					} else {
						monitor.LogPower(ctx, "logind_resume")
					}
				} else if sig.Name == "org.freedesktop.DBus.NameOwnerChanged" && networkErr == nil {
					refreshNetwork("NetworkManager service changed")
				} else if sig.Name == networkManager+".StateChanged" && len(sig.Body) == 1 && networkErr == nil {
					state, ok := sig.Body[0].(uint32)
					if !ok {
						continue
					}
					// Asleep, disconnecting and connecting are not confirmed loss.
					if state == 10 || state == 30 || state == 40 {
						monitor.Log(ctx, "info", fmt.Sprintf("NetworkManager · trigger=StateChanged · state=%d · action=observe_only", state))
						continue
					}
					id, offline, detail := networkState(state)
					send(detector.Report(ctx, "NetworkManager StateChanged", id, offline, detail))
				}
			}
		}
	}()
	return out
}

func networkState(state uint32) (string, bool, string) {
	detail := fmt.Sprintf("state=%d", state)
	switch state {
	case 20: // NM_STATE_DISCONNECTED
		return "", true, detail
	case 50, 60, 70: // Connected: local, site or global.
		return monitor.Available, false, detail
	default:
		return "", false, detail
	}
}
