//go:build android

package main

/*
#include <stdlib.h>
#include <android/api-level.h>
int platform_open_tun(const char *configuration);
int platform_protect(int fd);
*/
import "C"

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/netip"
	"os"
	"time"
	"unsafe"

	"golang.org/x/sys/unix"
	"tungo-app/platforms/internal/packets"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
	"tungo-app/vpn-backend/services/routing"
	"tungo-app/vpn-backend/services/vpnconnection"
	"tungo/vpn"
)

// Runner runs the VPN inside Android's VpnService, without an elevated process.
type Runner struct{}

// The factory creates an unopened adapter. Only Open asks VpnService for a TUN.
// The adapter owns the transferred descriptor until Close.
type tunnel struct {
	ctx           context.Context
	config        vpn.Configuration
	excluded      []string
	useExclusions bool
	file          *os.File
	opened        time.Time
}

func (t *tunnel) log(level, message string) {
	entry := journal.PlatformEntry(level, "ANDROID", message)
	journal.ForwardSessionLog(t.ctx, entry)
}

func (t *tunnel) Open(netip.Addr) (vpn.TunDevice, error) {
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
		"excluded_apps": t.excluded,
	}
	routes4, routes6 := t.config.TunnelRoutesV4, t.config.TunnelRoutesV6
	if t.useExclusions {
		routes4, routes6 = routing.ExcludedIPRoutes()
		args["exclude_routes"] = true
	}
	if active.IPv4.IsValid() {
		cidr, err := active.IPv4CIDR()
		if err != nil {
			return nil, err
		}
		args["ipv4"] = cidr
		args["routes4"] = routes4
	}
	if active.IPv6.IsValid() {
		cidr, err := active.IPv6CIDR()
		if err != nil {
			return nil, err
		}
		args["ipv6"] = cidr
		args["routes6"] = routes6
	}
	raw, err := json.Marshal(args)
	if err != nil {
		return nil, err
	}
	text := C.CString(string(raw))
	defer C.free(unsafe.Pointer(text))
	t.log("info", "Android TUN setup requested from VpnService")
	started := time.Now()
	fd := int(C.platform_open_tun(text))
	elapsed := time.Since(started).Milliseconds()
	if fd < 0 {
		t.log("warn", fmt.Sprintf("Android TUN setup failed · result=%d · elapsed_ms=%d", fd, elapsed))
		// Codes are shared with TunGoVpnService.openTun. JNI failure (-1)
		// is not the same as a denied Android VPN permission (-2).
		reason := models.NewError("tun_setup", "Android VPN interface setup failed")
		switch fd {
		case -2:
			reason = models.NewError("permission", "Android VPN permission missing or revoked")
		case -3:
			reason = models.NewError("tun_configuration", "Android rejected VPN interface configuration")
		}
		return nil, errors.Join(vpn.ErrTunSetupFailed, reason)
	}
	if err := unix.SetNonblock(fd, true); err != nil {
		unix.Close(fd)
		t.log("warn", "Android TUN returned by VpnService but nonblocking setup failed · error="+journal.ErrorMessage(err))
		return nil, err
	}
	file := os.NewFile(uintptr(fd), "vpn-tun")
	if file == nil {
		unix.Close(fd)
		t.log("warn", "Android TUN returned by VpnService but descriptor adoption failed")
		return nil, errors.New("invalid Android TUN descriptor")
	}
	device, err := packets.New(file)
	if err != nil {
		file.Close()
		return nil, errors.Join(vpn.ErrTunSetupFailed, err)
	}
	t.file = file
	t.opened = time.Now()
	t.log("info", fmt.Sprintf("Android TUN opened · setup_ms=%d", elapsed))
	return device, nil
}

func (t *tunnel) Close() error {
	if t.file == nil {
		return nil
	}
	now := time.Now()
	// Record the request before Close can unblock a pending TUN read.
	request := journal.PlatformEntry("info", "ANDROID", fmt.Sprintf(
		"Android TUN close requested · wall_elapsed_ms=%d · monotonic_elapsed_ms=%d",
		now.Round(0).Sub(t.opened.Round(0)).Milliseconds(), now.Sub(t.opened).Milliseconds()))
	err := t.file.Close()
	t.file = nil
	journal.ForwardSessionLog(t.ctx, request)
	if err != nil {
		t.log("warn", "Android TUN close failed · error="+journal.ErrorMessage(err))
	} else {
		t.log("info", "Android TUN closed")
	}
	return err
}

func (Runner) Run(ctx context.Context, config vpn.Configuration, update func(models.VPNConnectionSnapshot)) error {
	settings := vpnconnection.SessionRouting(ctx)
	useExclusions := settings.IPRoutePreset && C.android_get_device_api_level() >= 33
	if useExclusions {
		// Android 13+ uses exclusions instead of the legacy inclusion list.
		config.TunnelRoutesV4, config.TunnelRoutesV6 = nil, nil
	}
	return vpnconnection.RunTunnel(ctx, config, update, vpn.Options{
		ResumeProbes:  true,
		ProtectSocket: func(fd int) bool { return C.platform_protect(C.int(fd)) != 0 },
		TunFactory: func(config *vpn.Configuration) (vpn.TunManager, error) {
			return &tunnel{
				ctx:           ctx,
				config:        *config,
				excluded:      routing.ExcludedPackages(settings),
				useExclusions: useExclusions,
			}, nil
		},
	})
}
