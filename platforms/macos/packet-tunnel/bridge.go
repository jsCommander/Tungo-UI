//go:build darwin && cgo

package main

/*
#include <stdint.h>
#include <stddef.h>
typedef int (*tungo_open)(void *, const void *, size_t);
typedef int (*tungo_close)(void *);
typedef void (*tungo_done)(void *, int);
static inline int call_open(tungo_open fn, void *owner, const void *data, size_t size) {
    return fn(owner, data, size);
}
static inline int call_close(tungo_close fn, void *owner) { return fn(owner); }
static inline void call_done(tungo_done fn, void *owner, int failed) { fn(owner, failed); }
*/
import "C"

import (
	"context"
	"encoding/json"
	"errors"
	"net"
	"net/netip"
	"os"
	"runtime/cgo"
	"unsafe"

	"tungo-app/platforms/internal/packets"
	"tungo-app/platforms/macos"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
	"tungo/vpn"
)

type route struct {
	Address string `json:"address"`
	Mask    string `json:"mask"`
	Prefix  int    `json:"prefix"`
}

func ipRoute(address netip.Addr, bits int) route {
	r := route{Address: address.String(), Prefix: bits}
	if address.Is4() {
		r.Mask = net.IP(net.CIDRMask(bits, 32)).String()
	}
	return r
}

func ipRoutes(cidrs []string) ([]route, error) {
	routes := make([]route, 0, len(cidrs))
	for _, cidr := range cidrs {
		prefix, err := netip.ParsePrefix(cidr)
		if err != nil {
			return nil, errors.New("invalid VPN route")
		}
		routes = append(routes, ipRoute(prefix.Masked().Addr(), prefix.Bits()))
	}
	return routes, nil
}

type adapter struct {
	config vpn.Configuration
	owner  unsafe.Pointer
	open   C.tungo_open
	close  C.tungo_close
	active bool
	packet net.Conn
}

func (a *adapter) Open(remote netip.Addr) (vpn.TunDevice, error) {
	settings, err := a.config.ActiveSettings()
	if err != nil {
		return nil, err
	}
	routes4, err := ipRoutes(a.config.TunnelRoutesV4)
	if err != nil {
		return nil, err
	}
	routes6, err := ipRoutes(a.config.TunnelRoutesV6)
	if err != nil {
		return nil, err
	}
	args := map[string]any{
		"remote": remote.Unmap().String(), "mtu": settings.MTU,
		"routes4": routes4, "routes6": routes6,
	}
	dns := make([]string, 0, len(settings.DNSv4)+len(settings.DNSv6))
	if settings.HasIPv4() {
		args["ipv4"] = ipRoute(settings.IPv4, settings.IPv4Subnet.Bits())
		dns = append(dns, settings.DNSv4...)
	}
	if settings.HasIPv6() {
		args["ipv6"] = ipRoute(settings.IPv6, settings.IPv6Subnet.Bits())
		dns = append(dns, settings.DNSv6...)
	}
	args["dns"] = dns
	raw, err := json.Marshal(args)
	if err != nil {
		return nil, err
	}
	fd := C.call_open(a.open, a.owner, unsafe.Pointer(&raw[0]), C.size_t(len(raw)))
	if fd < 0 {
		return nil, errors.Join(vpn.ErrTunSetupFailed, models.NewError("tun_setup", "macOS rejected VPN network settings"))
	}
	a.active = true
	file := os.NewFile(uintptr(fd), "packet-flow")
	defer file.Close()
	a.packet, err = net.FileConn(file)
	if err != nil {
		return nil, errors.Join(vpn.ErrTunSetupFailed, err)
	}
	return packets.New(a.packet)
}

func (a *adapter) Close() error {
	if !a.active {
		return nil
	}
	if a.packet != nil {
		_ = a.packet.Close()
		a.packet = nil
	}
	if C.call_close(a.close, a.owner) != 0 {
		return errors.New("macOS did not clear VPN network settings")
	}
	a.active = false
	return nil
}

//export TunGoStart
func TunGoStart(socket *C.char, uid C.int, owner unsafe.Pointer, open C.tungo_open, close C.tungo_close, done C.tungo_done) C.uintptr_t {
	ctx, cancel := context.WithCancel(context.Background())
	handle := cgo.NewHandle(cancel)
	path := C.GoString(socket)
	journal.SilenceCoreLogs()
	go func() {
		defer cancel()
		err := macos.RunNetworkExtensionTunnel(ctx, path, int(uid), func(config *vpn.Configuration) (vpn.TunManager, error) {
			return &adapter{config: *config, owner: owner, open: open, close: close}, nil
		})
		var failed C.int
		if err != nil {
			failed = 1
		}
		C.call_done(done, owner, failed)
	}()
	return C.uintptr_t(handle)
}

//export TunGoStop
func TunGoStop(handle C.uintptr_t) {
	cgo.Handle(handle).Value().(context.CancelFunc)()
}

//export TunGoRelease
func TunGoRelease(handle C.uintptr_t) { cgo.Handle(handle).Delete() }

func main() {}
