//go:build android

package main

import "C"

import (
	"context"
	"sync"

	"tungo-app/platforms/internal/monitor"
	"tungo-app/vpn-backend/services/vpnconnection"
)

// Network availability spans VPN sessions. Android never selects a transport here.
var observations = struct {
	sync.Mutex
	status   int
	detector monitor.NetworkDetector
	pending  []vpnconnection.PlatformEvent
	notify   chan struct{}
}{status: -1}

func (Runner) WatchPlatformEvents(ctx context.Context) <-chan vpnconnection.PlatformEvent {
	ch := make(chan vpnconnection.PlatformEvent, 2)
	notify := make(chan struct{}, 1)
	observations.Lock()
	observations.detector = monitor.NetworkDetector{}
	ch <- androidNetworkEvent()
	observations.notify, observations.pending = notify, nil
	observations.Unlock()
	go func() {
		defer close(ch)
		defer func() {
			observations.Lock()
			defer observations.Unlock()
			if observations.notify == notify {
				observations.notify, observations.pending = nil, nil
			}
		}()
		for {
			select {
			case <-ctx.Done():
				return
			case <-notify:
				observations.Lock()
				if observations.notify != notify {
					observations.Unlock()
					return
				}
				pending := observations.pending
				observations.pending = nil
				observations.Unlock()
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
	if observations.status == 1 {
		id = monitor.Available
	}
	return observations.detector.Observe(id, observations.status == 0)
}

//export TungoAndroidNetwork
func TungoAndroidNetwork(status C.int) C.int {
	observations.Lock()
	defer observations.Unlock()
	observations.status = int(status)
	return enqueueLocked(androidNetworkEvent())
}

func enqueueLocked(event vpnconnection.PlatformEvent) C.int {
	if observations.notify == nil {
		return -1 // Cached for the next watcher.
	}
	if event == 0 {
		return 0 // No transition.
	}
	// Coalesce wake-ups, never overwrite a loss with a rapid recovery.
	observations.pending = append(observations.pending, event)
	select {
	case observations.notify <- struct{}{}:
	default:
	}
	return 1 // Queued, not necessarily processed yet.
}
