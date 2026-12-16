//go:build windows

package windows

import (
	"encoding/binary"
	"errors"
	"net"
	"net/netip"
	"strings"

	"golang.org/x/sys/windows"
)

func (Runner) BindAvailabilitySocket(network string, fd uintptr, _ netip.Addr, tunnelName string) error {
	device, err := net.InterfaceByName(tunnelName)
	if err != nil || device.Flags&net.FlagUp == 0 {
		return errors.New("tunnel interface unavailable")
	}
	// Winsock uses option 31 for both IP_UNICAST_IF and IPV6_UNICAST_IF.
	const unicastInterface = 31
	socket := windows.Handle(fd)
	if strings.HasSuffix(network, "6") {
		return windows.SetsockoptInt(socket, windows.IPPROTO_IPV6, unicastInterface, device.Index)
	}
	var networkOrder [4]byte
	binary.BigEndian.PutUint32(networkOrder[:], uint32(device.Index))
	return windows.SetsockoptInt(socket, windows.IPPROTO_IP, unicastInterface, int(binary.NativeEndian.Uint32(networkOrder[:])))
}
