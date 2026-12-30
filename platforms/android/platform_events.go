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

// The Android monitors publish through JNI. Network observations span VPN
// sessions; the power decision is only valid for the active session.
var observations = struct {
	sync.Mutex
	handle   int64
	detector monitor.NetworkDetector
	power    vpnconnection.PlatformEvent
	pending  []vpnconnection.PlatformEvent
	notify   chan struct{}
}{handle: -1}

func resetSessionPower() {
	observations.Lock()
	defer observations.Unlock()
	observations.power = 0
}

func (Runner) WatchPlatformEvents(ctx context.Context) <-chan vpnconnection.PlatformEvent {
	ch := make(chan vpnconnection.PlatformEvent, 2)
	notify := make(chan struct{}, 1)
	observations.Lock()
	observations.detector = monitor.NetworkDetector{}
	// A routing change can replace the watcher while the service is asleep.
	if observations.power == vpnconnection.DeviceGoingToSleep {
		ch <- observations.power
	}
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
	if observations.handle != -1 && observations.handle != 0 {
		id = strconv.FormatInt(observations.handle, 10)
	}
	return observations.detector.Observe(id, observations.handle == 0)
}

//export TungoAndroidNetwork
func TungoAndroidNetwork(handle C.longlong) C.int {
	observations.Lock()
	defer observations.Unlock()
	observations.handle = int64(handle)
	return enqueueLocked(androidNetworkEvent())
}

//export TungoAndroidPower
func TungoAndroidPower(sleeping C.int) {
	observations.Lock()
	defer observations.Unlock()
	event := vpnconnection.DeviceWokeUp
	if sleeping != 0 {
		event = vpnconnection.DeviceGoingToSleep
	}
	observations.power = event
	enqueueLocked(event)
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
