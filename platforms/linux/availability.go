//go:build linux && !android

package linux

import (
	"errors"
	"net"
	"net/netip"

	"golang.org/x/sys/unix"
)

func (Runner) BindAvailabilitySocket(_ string, fd uintptr, _ netip.Addr, tunnelName string) error {
	device, err := net.InterfaceByName(tunnelName)
	if err != nil || device.Flags&net.FlagPointToPoint == 0 {
		return errors.New("tunnel interface unavailable")
	}
	return unix.BindToDevice(int(fd), device.Name)
}
