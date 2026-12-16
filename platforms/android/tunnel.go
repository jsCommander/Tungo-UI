//go:build android

package main

/*
#include <stdlib.h>
int platform_open_tun(const char *configuration);
int platform_protect(int fd);
int platform_bind_availability(int fd, const char *source);
*/
import "C"

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/netip"
	"os"
	"unsafe"

	"golang.org/x/sys/unix"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/routing"
	"tungo-app/vpn-backend/services/vpnconnection"
	"tungo/vpn"
)

// Runner runs the VPN inside Android's VpnService, without an elevated process.
type Runner struct{}

func (Runner) BindAvailabilitySocket(_ string, fd uintptr, source netip.Addr, _ string) error {
	address := C.CString(source.String())
	defer C.free(unsafe.Pointer(address))
	if C.platform_bind_availability(C.int(fd), address) == 0 {
		return errors.New("Android did not bind the probe to the VPN network")
	}
	return nil
}

// The factory creates an unopened adapter. Only Open asks VpnService for a TUN.
// The adapter owns the transferred descriptor until Close.
type tunnel struct {
	config   vpn.Configuration
	excluded []string
	file     *os.File
}

func (t *tunnel) Open(netip.Addr) (io.ReadWriter, error) {
	if t.file != nil {
		return nil, errors.New("Android TUN is already open")
	}
	active, err := t.config.ActiveSettings()
	if err != nil {
		return nil, err
	}
	args := map[string]any{
		"mtu": active.MTU, "ipv4": "", "ipv6": "",
		"dns4": active.DNSv4, "dns6": active.DNSv6,
		"routes4": t.config.TunnelRoutesV4, "routes6": t.config.TunnelRoutesV6,
		"excluded_apps": t.excluded,
	}
	if active.IPv4.IsValid() {
		cidr, err := active.IPv4CIDR()
		if err != nil {
			return nil, err
		}
		args["ipv4"] = cidr
	}
	if active.IPv6.IsValid() {
		cidr, err := active.IPv6CIDR()
		if err != nil {
			return nil, err
		}
		args["ipv6"] = cidr
	}
	raw, err := json.Marshal(args)
	if err != nil {
		return nil, err
	}
	text := C.CString(string(raw))
	defer C.free(unsafe.Pointer(text))
	fd := int(C.platform_open_tun(text))
	if fd < 0 {
		// Codes are shared with TunGoVpnService.openTun. JNI failure (-1)
		// is not the same as a denied Android VPN permission (-2).
		reason := models.NewError("tun_setup", "Android не смог создать VPN-туннель.")
		switch fd {
		case -2:
			reason = models.NewError("permission", "Разрешение Android на VPN отсутствует или отозвано. Подтвердите его и проверьте, не выбран ли другой VPN.")
		case -3:
			reason = models.NewError("tun_configuration", "Android отклонил сетевые настройки VPN-профиля.")
		}
		return nil, errors.Join(vpn.ErrTunSetupFailed, reason)
	}
	if err := unix.SetNonblock(fd, true); err != nil {
		unix.Close(fd)
		return nil, err
	}
	file := os.NewFile(uintptr(fd), "vpn-tun")
	if file == nil {
		unix.Close(fd)
		return nil, errors.New("invalid Android TUN descriptor")
	}
	t.file = file
	return file, nil
}

func (t *tunnel) Close() error {
	if t.file == nil {
		return nil
	}
	err := t.file.Close()
	t.file = nil
	return err
}

func (Runner) Run(ctx context.Context, config vpn.Configuration, update func(models.VPNConnectionSnapshot)) error {
	return vpnconnection.RunTunnel(ctx, config, update, vpn.Options{
		ProtectSocket: func(fd int) bool { return C.platform_protect(C.int(fd)) != 0 },
		TunFactory: func(config *vpn.Configuration) (vpn.TunManager, error) {
			return &tunnel{
				config:   *config,
				excluded: routing.ExcludedPackages(vpnconnection.SessionRouting(ctx), routing.Preset()),
			}, nil
		},
	})
}
