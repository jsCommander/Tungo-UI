//go:build darwin

package macos

import (
	"context"
	"errors"
	"fmt"
	"net"
	"os"
	"slices"
	"strings"
	"sync"
	"sync/atomic"

	"github.com/ebitengine/purego"
	"golang.org/x/net/route"
	"golang.org/x/sys/unix"
	"tungo-app/platforms/internal/monitor"
	"tungo-app/vpn-backend/services/journal"
	"tungo-app/vpn-backend/services/vpnconnection"
)

func (Runner) WatchPlatformEvents(ctx context.Context) <-chan vpnconnection.PlatformEvent {
	out := make(chan vpnconnection.PlatformEvent)
	go func() {
		defer close(out)
		power := make(chan vpnconnection.PlatformEvent, 4)
		stop, err := watchPower(ctx, power)
		if err == nil {
			defer stop()
		} else {
			monitor.Log(ctx, "warn", "IOKit power registration failed · reason="+journal.ErrorMessage(err))
			power = nil
		}
		changes := watchRoutes(ctx)
		monitor.Log(ctx, "info", fmt.Sprintf("macOS notifications · IOKit=%t · AF_ROUTE=%t", power != nil, changes != nil))
		if changes == nil && power == nil {
			return
		}
		send := func(event vpnconnection.PlatformEvent) {
			if event == 0 {
				return
			}
			select {
			case out <- event:
			case <-ctx.Done():
			}
		}
		var detector monitor.NetworkDetector
		refresh := func(source string) {
			if changes == nil {
				send(detector.Report(ctx, source, "", false, "AF_ROUTE unavailable"))
				return
			}
			id, offline, detail := currentNetwork()
			send(detector.Report(ctx, source, id, offline, detail))
		}
		refresh("Initial route snapshot")
		if power == nil {
			send(vpnconnection.PowerMonitorUnavailable)
		}
		for {
			select {
			case <-ctx.Done():
				return
			case event := <-power:
				if event == vpnconnection.DeviceWokeUp {
					monitor.Log(ctx, "info", "IOKit systemHasPoweredOn")
					// Never resume based on the network seen before suspend.
					refresh("Wake route snapshot")
				} else {
					monitor.Log(ctx, "info", "IOKit systemWillSleep")
				}
				send(event)
			case source, open := <-changes:
				if !open {
					changes = nil
					source = "Routing socket closed"
					if power == nil {
						return
					}
				}
				refresh(source)
			}
		}
	}()
	return out
}

// Subscribe before reading the initial routes. Closing the nonblocking file
// interrupts the Go poller even when no further routing messages arrive.
func watchRoutes(ctx context.Context) <-chan string {
	fd, err := unix.Socket(unix.AF_ROUTE, unix.SOCK_RAW, unix.AF_UNSPEC)
	if err != nil {
		monitor.Log(ctx, "warn", "AF_ROUTE socket creation failed · reason="+journal.ErrorMessage(err))
		return nil
	}
	unix.CloseOnExec(fd)
	if err := unix.SetNonblock(fd, true); err != nil {
		_ = unix.Close(fd)
		monitor.Log(ctx, "warn", "AF_ROUTE nonblocking setup failed · reason="+journal.ErrorMessage(err))
		return nil
	}
	socket := os.NewFile(uintptr(fd), "routing socket")
	changes := make(chan string, 1)
	go func() {
		defer close(changes)
		defer socket.Close()
		stop := context.AfterFunc(ctx, func() { _ = socket.Close() })
		defer stop()
		buf := make([]byte, 64*1024)
		for ctx.Err() == nil {
			n, err := socket.Read(buf)
			if err != nil && !errors.Is(err, unix.ENOBUFS) {
				monitor.Log(ctx, "warn", "AF_ROUTE read failed · reason="+journal.ErrorMessage(err))
				return
			}
			source := "AF_ROUTE buffer overflow"
			if err == nil {
				source = networkChange(buf[:n])
				if source == "" {
					continue
				}
			}
			select {
			case changes <- source:
			case <-ctx.Done():
				return
			}
		}
	}()
	return changes
}

func networkChange(data []byte) string {
	messages, err := route.ParseRIB(route.RIBTypeRoute, data)
	if err != nil {
		return "AF_ROUTE parse failed; refreshing routes"
	}
	for _, msg := range messages {
		switch m := msg.(type) {
		case *route.InterfaceMessage:
			return "AF_ROUTE interface changed"
		case *route.InterfaceAddrMessage:
			return "AF_ROUTE interface address changed"
		case *route.RouteMessage:
			switch m.Type {
			case unix.RTM_ADD, unix.RTM_DELETE, unix.RTM_CHANGE:
				if isDefaultRoute(m) {
					switch m.Type {
					case unix.RTM_ADD:
						return "AF_ROUTE default route added"
					case unix.RTM_DELETE:
						return "AF_ROUTE default route removed"
					default:
						return "AF_ROUTE default route changed"
					}
				}
			}
		}
	}
	return ""
}

func isDefaultRoute(m *route.RouteMessage) bool {
	if len(m.Addrs) <= unix.RTAX_NETMASK || m.Flags&unix.RTF_HOST != 0 {
		return false
	}
	mask := m.Addrs[unix.RTAX_NETMASK]
	switch dst := m.Addrs[unix.RTAX_DST].(type) {
	case *route.Inet4Addr:
		v, ok := mask.(*route.Inet4Addr)
		return dst.IP == [4]byte{} && (mask == nil || ok && v.IP == [4]byte{})
	case *route.Inet6Addr:
		v, ok := mask.(*route.Inet6Addr)
		return dst.IP == [16]byte{} && (mask == nil || ok && v.IP == [16]byte{})
	}
	return false
}

func currentNetwork() (string, bool, string) {
	data, err := route.FetchRIB(unix.AF_UNSPEC, route.RIBTypeRoute, 0)
	if err != nil {
		return "", false, "FetchRIB failed · reason=" + journal.ErrorMessage(err)
	}
	messages, err := route.ParseRIB(route.RIBTypeRoute, data)
	if err != nil {
		return "", false, "ParseRIB failed · reason=" + journal.ErrorMessage(err)
	}
	var routes []string
	var down, failed int
	for _, msg := range messages {
		m, ok := msg.(*route.RouteMessage)
		if !ok || !isDefaultRoute(m) || m.Flags&unix.RTF_UP == 0 || m.Flags&unix.RTF_IFSCOPE != 0 {
			continue
		}
		iface, err := net.InterfaceByIndex(m.Index)
		if err != nil {
			failed++
			continue
		}
		if strings.HasPrefix(iface.Name, "utun") || iface.Flags&net.FlagLoopback != 0 {
			continue
		}
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagRunning == 0 {
			down++
			continue
		}
		routes = append(routes, fmt.Sprintf("%d:%d:%v", m.Index, m.Addrs[unix.RTAX_DST].Family(), m.Addrs[unix.RTAX_GATEWAY]))
	}
	slices.Sort(routes)
	return strings.Join(routes, ","), len(routes) == 0 && failed == 0,
		fmt.Sprintf("active_routes=%d · down=%d · interface_errors=%d", len(routes), down, failed)
}

// IOKit/IOMessage.h. Only the two sleep requests require acknowledgement.
const (
	canSystemSleep     = 0xe0000270
	systemWillSleep    = 0xe0000280
	systemHasPoweredOn = 0xe0000300
)

type powerAPI struct {
	register     func(uintptr, *uintptr, uintptr, *uint32) uint32
	deregister   func(*uint32) int32
	allow        func(uint32, uintptr) int32
	closeService func(uint32) int32
	setQueue     func(uintptr, uintptr)
	destroyPort  func(uintptr)
	createQueue  func(string, uintptr) uintptr
	release      func(uintptr)
	callback     uintptr
}

// Keep one callback and library handle for the process. IOKit receives only
// a numeric registration ID, never a pointer into the Go heap.
var loadPowerAPI = sync.OnceValues(func() (*powerAPI, error) {
	lib, err := purego.Dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", purego.RTLD_NOW|purego.RTLD_LOCAL)
	if err != nil {
		return nil, err
	}
	api := new(powerAPI)
	for name, target := range map[string]any{
		"IORegisterForSystemPower":           &api.register,
		"IODeregisterForSystemPower":         &api.deregister,
		"IOAllowPowerChange":                 &api.allow,
		"IOServiceClose":                     &api.closeService,
		"IONotificationPortSetDispatchQueue": &api.setQueue,
		"IONotificationPortDestroy":          &api.destroyPort,
		"dispatch_queue_create":              &api.createQueue,
		"dispatch_release":                   &api.release,
	} {
		handle := lib
		if strings.HasPrefix(name, "dispatch_") {
			handle = purego.RTLD_DEFAULT // libSystem, already loaded by Go.
		}
		symbol, err := purego.Dlsym(handle, name)
		if err != nil {
			_ = purego.Dlclose(lib)
			return nil, err
		}
		purego.RegisterFunc(target, symbol)
	}
	api.callback = purego.NewCallback(powerNotification)
	return api, nil
})

var powerID atomic.Uintptr
var listeners sync.Map

type powerListener struct {
	mu      sync.Mutex
	service uint32
	allow   func(uint32, uintptr) int32
	events  chan vpnconnection.PlatformEvent
	ctx     context.Context
}

func powerNotification(id uintptr, _ uint32, message uint32, token uintptr) {
	value, ok := listeners.Load(id)
	if !ok {
		return
	}
	l := value.(*powerListener)
	l.mu.Lock()
	defer l.mu.Unlock()
	if l.service == 0 {
		return
	}
	var event vpnconnection.PlatformEvent
	switch message {
	case canSystemSleep:
		l.allow(l.service, token)
		return
	case systemWillSleep:
		l.allow(l.service, token)
		event = vpnconnection.DeviceGoingToSleep
	case systemHasPoweredOn:
		event = vpnconnection.DeviceWokeUp
	default:
		return
	}
	select {
	case l.events <- event:
	case <-l.ctx.Done():
	}
}

func watchPower(ctx context.Context, events chan vpnconnection.PlatformEvent) (func(), error) {
	api, err := loadPowerAPI()
	if err != nil {
		return nil, err
	}
	queue := api.createQueue("io.tungo.power", 0)
	if queue == 0 {
		return nil, errors.New("power queue unavailable")
	}
	id := powerID.Add(1)
	var port uintptr
	var notifier uint32
	service := api.register(id, &port, api.callback, &notifier)
	if service == 0 {
		api.release(queue)
		return nil, errors.New("system power notifications unavailable")
	}
	l := &powerListener{service: service, allow: api.allow, ctx: ctx, events: events}
	listeners.Store(id, l)
	api.setQueue(port, queue)
	return func() {
		listeners.Delete(id)
		l.mu.Lock()
		l.service = 0
		l.mu.Unlock()
		api.deregister(&notifier)
		api.destroyPort(port)
		api.closeService(service)
		api.release(queue)
	}, nil
}
