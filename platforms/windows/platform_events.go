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
		changed := make(chan struct{}, 1)
		routes, err := winipcfg.RegisterRouteChangeCallback(func(_ winipcfg.MibNotificationType, row *winipcfg.MibIPforwardRow2) {
			if row == nil || row.DestinationPrefix.PrefixLength == 0 {
				select {
				case changed <- struct{}{}:
				default:
				}
			}
		})
		if err == nil {
			defer routes.Unregister()
		}
		power := make(chan vpnconnection.PlatformEvent, 4)
		id := listenerID.Add(1)
		powerListeners.Store(id, powerListener{ctx, power})
		defer powerListeners.Delete(id)
		dll := windows.NewLazySystemDLL("powrprof.dll")
		register := dll.NewProc("PowerRegisterSuspendResumeNotification")
		var handle uintptr
		if register.Find() == nil {
			params := [2]uintptr{powerCallback, id}
			if code, _, _ := register.Call(2, uintptr(unsafe.Pointer(&params)), uintptr(unsafe.Pointer(&handle))); code == 0 {
				defer dll.NewProc("PowerUnregisterSuspendResumeNotification").Call(handle)
			}
		}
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
		refreshNetwork := func() {
			if err == nil {
				send(detector.Observe(defaultRoutes()))
			}
		}
		if err == nil {
			refreshNetwork()
		} else {
			send(vpnconnection.NetworkStatusUnknown)
		}
		for {
			select {
			case <-ctx.Done():
				return
			case <-changed:
				refreshNetwork()
			case event := <-power:
				if event == vpnconnection.DeviceWokeUp {
					refreshNetwork()
				}
				send(event)
			}
		}
	}()
	return out
}

func defaultRoutes() (string, bool) {
	rows, err := winipcfg.GetIPForwardTable2(windows.AF_UNSPEC)
	if err != nil {
		return "", false
	}
	var paths []string
	for _, row := range rows {
		if row.DestinationPrefix.PrefixLength != 0 || row.NextHop.Addr().IsUnspecified() {
			continue
		}
		if adapter, err := row.InterfaceLUID.Interface(); err == nil && adapter.OperStatus == winipcfg.IfOperStatusUp {
			paths = append(paths, fmt.Sprintf("%d:%s:%d", row.InterfaceIndex, row.NextHop.Addr(), row.Metric))
		}
	}
	slices.Sort(paths)
	return strings.Join(paths, ","), len(paths) == 0
}
