//go:build android

package main

/*
#cgo LDFLAGS: -landroid
#include <android/multinetwork.h>
#include <netdb.h>
#include <stdlib.h>

int64_t platform_availability_network(const char *source);
*/
import "C"

import (
	"context"
	"fmt"
	"net"
	"net/netip"
	"unsafe"
)

type androidAvailabilityError struct {
	message string
	cause   error
}

func (e androidAvailabilityError) Error() string                  { return e.message }
func (e androidAvailabilityError) AvailabilityDiagnostic() string { return e.message }
func (e androidAvailabilityError) Unwrap() error                  { return e.cause }

func availabilityFamily(source netip.Addr) string {
	if source.Is4() {
		return "IPv4"
	}
	return "IPv6"
}

func availabilityNetwork(source netip.Addr) (C.net_handle_t, error) {
	address := C.CString(source.String())
	defer C.free(unsafe.Pointer(address))
	result := C.platform_availability_network(address)
	var reason string
	// Status values shared with service_jni.c and TunGoVpnService.kt.
	switch result {
	case -1:
		reason = "JNI call failed"
	case -2:
		reason = "VPN service is unavailable"
	case -3:
		reason = "Android returned no visible networks"
	case -4:
		reason = "Android returned networks but none marked as VPN"
	case -5:
		reason = "visible VPN networks do not have the tunnel address"
	case -6:
		reason = "multiple visible VPN networks have the tunnel address"
	case -7:
		reason = "no match and Android did not return capabilities for every visible network"
	case -8:
		reason = "Android denied access to network information"
	case -9:
		reason = "Android network query failed"
	case -10:
		reason = "no match and Android did not return link properties for every visible VPN network"
	case 0:
		reason = "Android returned an invalid network handle"
	default:
		return C.net_handle_t(result), nil
	}
	return 0, androidAvailabilityError{message: fmt.Sprintf("Android VPN network lookup (%s): %s", availabilityFamily(source), reason)}
}

func (Runner) BindAvailabilitySocket(_ string, fd uintptr, source netip.Addr, _ string) error {
	network, err := availabilityNetwork(source)
	if err != nil {
		return err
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
	network, err := availabilityNetwork(source)
	if err != nil {
		return nil, err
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
		reason := "lookup failed"
		switch code {
		case C.EAI_NONAME, C.EAI_NODATA:
			reason = "no address returned"
		case C.EAI_AGAIN:
			reason = "temporary failure"
		}
		return nil, androidAvailabilityError{
			message: fmt.Sprintf("Android VPN DNS (%s): %s (getaddrinfo code %d)", availabilityFamily(source), reason, int(code)),
			cause: &net.DNSError{
				Err:         "Android VPN resolver failed",
				IsNotFound:  code == C.EAI_NONAME || code == C.EAI_NODATA,
				IsTemporary: code == C.EAI_AGAIN,
			},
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
