//go:build android

package main

import "C"

import (
	"context"
	"strconv"
	"sync"

	"tungo-app/platforms/internal/monitor"
	"tungo-app/vpn-backend/services/vpnconnection"
)

// TunGoVpnService.watchNetwork receives ConnectivityManager callbacks and
// calls TungoAndroidNetwork through service_jni.c, even between VPN sessions.
var network = struct {
	sync.Mutex
	handle   int64
	detector monitor.NetworkDetector
	pending  []vpnconnection.PlatformEvent
	notify   chan struct{}
}{handle: -1}

func (Runner) WatchPlatformEvents(ctx context.Context) <-chan vpnconnection.PlatformEvent {
	ch := make(chan vpnconnection.PlatformEvent, 1)
	notify := make(chan struct{}, 1)
	network.Lock()
	network.detector = monitor.NetworkDetector{}
	ch <- androidNetworkEvent()
	network.notify, network.pending = notify, nil
	network.Unlock()
	go func() {
		defer close(ch)
		defer func() {
			network.Lock()
			defer network.Unlock()
			if network.notify == notify {
				network.notify, network.pending = nil, nil
			}
		}()
		for {
			select {
			case <-ctx.Done():
				return
			case <-notify:
				network.Lock()
				if network.notify != notify {
					network.Unlock()
					return
				}
				pending := network.pending
				network.pending = nil
				network.Unlock()
				for _, event := range pending {
					select {
					case ch <- event:
					case <-ctx.Done():
						return
					}
				}
			}
		}
	}()
	return ch
}

func androidNetworkEvent() vpnconnection.PlatformEvent {
	id := ""
	if network.handle != -1 && network.handle != 0 {
		id = strconv.FormatInt(network.handle, 10)
	}
	return network.detector.Observe(id, network.handle == 0)
}

//export TungoAndroidNetwork
func TungoAndroidNetwork(handle C.longlong) C.int {
	network.Lock()
	defer network.Unlock()
	network.handle = int64(handle)
	event := androidNetworkEvent()
	if network.notify == nil {
		return -1 // Cached for the next watcher.
	}
	if event == 0 {
		return 0 // No transition.
	}
	// Coalesce wake-ups, never overwrite a loss with a rapid recovery.
	network.pending = append(network.pending, event)
	select {
	case network.notify <- struct{}{}:
	default:
	}
	return 1 // Queued, not necessarily processed yet.
}
