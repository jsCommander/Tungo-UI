//go:build android

package main

/*
#cgo LDFLAGS: -landroid
#include <android/multinetwork.h>
#include <netdb.h>
#include <stdlib.h>

uint64_t platform_availability_network(const char *source);
*/
import "C"

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"unsafe"
)

func availabilityNetwork(source netip.Addr) C.net_handle_t {
	address := C.CString(source.String())
	defer C.free(unsafe.Pointer(address))
	return C.net_handle_t(C.platform_availability_network(address))
}

func (Runner) BindAvailabilitySocket(_ string, fd uintptr, source netip.Addr, _ string) error {
	network := availabilityNetwork(source)
	if network == 0 {
		return errors.New("Android VPN network not found")
	}
	if result, err := C.android_setsocknetwork(network, C.int(fd)); result != 0 {
		return err
	}
	return nil
}

func (Runner) LookupAvailabilityIP(ctx context.Context, source netip.Addr, host string) ([]netip.Addr, error) {
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	network := availabilityNetwork(source)
	if network == 0 {
		return nil, errors.New("Android VPN network not found")
	}
	name := C.CString(host)
	defer C.free(unsafe.Pointer(name))
	hints := C.struct_addrinfo{ai_family: C.AF_INET6, ai_socktype: C.SOCK_STREAM}
	if source.Is4() {
		hints.ai_family = C.AF_INET
	}
	var results *C.struct_addrinfo
	code := C.android_getaddrinfofornetwork(network, name, nil, &hints, &results)
	if results != nil {
		defer C.freeaddrinfo(results)
	}
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	if code != 0 {
		return nil, &net.DNSError{
			Err:         "Android VPN resolver failed",
			IsNotFound:  code == C.EAI_NONAME || code == C.EAI_NODATA,
			IsTemporary: code == C.EAI_AGAIN,
		}
	}
	var addresses []netip.Addr
	for result := results; result != nil; result = result.ai_next {
		var text [C.NI_MAXHOST]C.char
		if C.getnameinfo(result.ai_addr, result.ai_addrlen, &text[0], C.size_t(len(text)), nil, 0, C.NI_NUMERICHOST) == 0 {
			if address, err := netip.ParseAddr(C.GoString(&text[0])); err == nil {
				addresses = append(addresses, address)
			}
		}
	}
	return addresses, nil
}
