//go:build windows

package windows

import (
	"context"
	"fmt"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"unsafe"

	"golang.org/x/sys/windows"
	"golang.zx2c4.com/wireguard/windows/tunnel/winipcfg"
	"tungo-app/platforms/internal/monitor"
	"tungo-app/vpn-backend/services/journal"
	"tungo-app/vpn-backend/services/vpnconnection"
)

var powerListeners sync.Map
var listenerID atomic.Uintptr

type powerListener struct {
	ctx    context.Context
	events chan vpnconnection.PlatformEvent
}

// Windows callback addresses cannot be freed, so reuse one across sessions.
var powerCallback = windows.NewCallback(func(id, event, _ uintptr) uintptr {
	var notification vpnconnection.PlatformEvent
	switch event {
	case 4: // PBT_APMSUSPEND
		notification = vpnconnection.DeviceGoingToSleep
	case 18, 7: // PBT_APMRESUMEAUTOMATIC, PBT_APMRESUMESUSPEND
		notification = vpnconnection.DeviceWokeUp
	default:
		return 0
	}
	if v, ok := powerListeners.Load(id); ok {
		l := v.(powerListener)
		select {
		case l.events <- notification:
		case <-l.ctx.Done():
		}
	}
	return 0
})

func (Runner) WatchPlatformEvents(ctx context.Context) <-chan vpnconnection.PlatformEvent {
	out := make(chan vpnconnection.PlatformEvent)
	go func() {
		defer close(out)
		changed := make(chan string, 1)
		var merged atomic.Uint64
		notify := func(source string) {
			select {
			case changed <- source:
			default:
				merged.Add(1)
			}
		}
		routes, routeErr := winipcfg.RegisterRouteChangeCallback(func(kind winipcfg.MibNotificationType, row *winipcfg.MibIPforwardRow2) {
			if row == nil || row.DestinationPrefix.PrefixLength == 0 {
				notify("Default route " + changeName(kind))
			}
		})
		if routeErr == nil {
			defer routes.Unregister()
		} else {
			monitor.Log(ctx, "warn", "Route notification registration failed · reason="+journal.ErrorMessage(routeErr))
		}
		interfaces, interfaceErr := winipcfg.RegisterInterfaceChangeCallback(func(kind winipcfg.MibNotificationType, _ *winipcfg.MibIPInterfaceRow) {
			notify("IP interface " + changeName(kind))
		})
		if interfaceErr == nil {
			defer interfaces.Unregister()
		} else {
			monitor.Log(ctx, "warn", "Interface notification registration failed · reason="+journal.ErrorMessage(interfaceErr))
		}
		power := make(chan vpnconnection.PlatformEvent, 4)
		id := listenerID.Add(1)
		powerListeners.Store(id, powerListener{ctx, power})
		defer powerListeners.Delete(id)
		dll := windows.NewLazySystemDLL("powrprof.dll")
		register := dll.NewProc("PowerRegisterSuspendResumeNotification")
		var handle uintptr
		if err := register.Find(); err == nil {
			params := [2]uintptr{powerCallback, id}
			if code, _, _ := register.Call(2, uintptr(unsafe.Pointer(&params)), uintptr(unsafe.Pointer(&handle))); code == 0 {
				defer dll.NewProc("PowerUnregisterSuspendResumeNotification").Call(handle)
			} else {
				monitor.Log(ctx, "warn", fmt.Sprintf("PowerRegisterSuspendResumeNotification failed · code=%d", code))
				power = nil
			}
		} else {
			monitor.Log(ctx, "warn", "PowerRegisterSuspendResumeNotification unavailable · reason="+journal.ErrorMessage(err))
			power = nil
		}
		monitor.Log(ctx, "info", fmt.Sprintf("Windows notifications · routes=%t · interfaces=%t · power=%t", routeErr == nil, interfaceErr == nil, power != nil))
		var detector monitor.NetworkDetector
		send := func(event vpnconnection.PlatformEvent) {
			if event == 0 {
				return
			}
			select {
			case out <- event:
			case <-ctx.Done():
			}
		}
		refreshNetwork := func(source string) {
			if routeErr == nil || interfaceErr == nil {
				id, offline, detail := defaultRoutes()
				send(detector.Report(ctx, source, id, offline, detail))
			}
		}
		if routeErr == nil || interfaceErr == nil {
			refreshNetwork("Initial route snapshot")
		} else {
			send(vpnconnection.NetworkStatusUnknown)
		}
		if power == nil {
			send(vpnconnection.PowerMonitorUnavailable)
		}
		for {
			select {
			case <-ctx.Done():
				return
			case source := <-changed:
				refreshNetwork(fmt.Sprintf("%s · coalesced=%d", source, merged.Swap(0)))
			case event := <-power:
				if event == vpnconnection.DeviceWokeUp {
					monitor.Log(ctx, "info", "Windows power notification: resume")
					refreshNetwork("Wake route snapshot")
				} else {
					monitor.Log(ctx, "info", "Windows power notification: suspend")
				}
				send(event)
			}
		}
	}()
	return out
}

func changeName(kind winipcfg.MibNotificationType) string {
	switch kind {
	case winipcfg.MibAddInstance:
		return "added"
	case winipcfg.MibDeleteInstance:
		return "removed"
	default:
		return "changed"
	}
}

func defaultRoutes() (string, bool, string) {
	rows, err := winipcfg.GetIPForwardTable2(windows.AF_UNSPEC)
	if err != nil {
		return "", false, "GetIPForwardTable2 failed · reason=" + journal.ErrorMessage(err)
	}
	var paths []string
	var down, failed int
	for _, row := range rows {
		if row.DestinationPrefix.PrefixLength != 0 || row.NextHop.Addr().IsUnspecified() {
			continue
		}
		if adapter, err := row.InterfaceLUID.Interface(); err != nil {
			failed++
		} else if adapter.OperStatus == winipcfg.IfOperStatusUp {
			paths = append(paths, fmt.Sprintf("%d:%s:%d", row.InterfaceIndex, row.NextHop.Addr(), row.Metric))
		} else {
			down++
		}
	}
	slices.Sort(paths)
	return strings.Join(paths, ","), len(paths) == 0 && failed == 0,
		fmt.Sprintf("active_routes=%d · down=%d · adapter_errors=%d", len(paths), down, failed)
}
