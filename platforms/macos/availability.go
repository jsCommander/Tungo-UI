//go:build darwin

package macos

import (
	"errors"
	"net"
	"net/netip"
	"strings"

	"golang.org/x/sys/unix"
)

func (Runner) BindAvailabilitySocket(network string, fd uintptr, source netip.Addr, _ string) error {
	// macOS assigns the utun name at open time. Match its session address.
	interfaces, err := net.Interfaces()
	if err != nil {
		return err
	}
	var index int
	for _, device := range interfaces {
		if !strings.HasPrefix(device.Name, "utun") {
			continue
		}
		addresses, err := device.Addrs()
		if err != nil {
			continue
		}
		for _, address := range addresses {
			prefix, err := netip.ParsePrefix(address.String())
			if err == nil && prefix.Addr() == source {
				if index != 0 {
					return errors.New("tunnel address is ambiguous")
				}
				index = device.Index
			}
		}
	}
	if index == 0 {
		return errors.New("tunnel interface unavailable")
	}
	if strings.HasSuffix(network, "6") {
		return unix.SetsockoptInt(int(fd), unix.IPPROTO_IPV6, unix.IPV6_BOUND_IF, index)
	}
	return unix.SetsockoptInt(int(fd), unix.IPPROTO_IP, unix.IP_BOUND_IF, index)
}
