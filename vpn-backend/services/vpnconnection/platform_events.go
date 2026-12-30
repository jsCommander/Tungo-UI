package vpnconnection

import (
	"context"
	"errors"
	"fmt"
	"time"

	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
	"tungo/vpn"
)

type PlatformEvent uint8

const (
	DeviceGoingToSleep PlatformEvent = iota + 1
	DeviceWokeUp
	NetworkBecameUnavailable
	NetworkBecameAvailable
	ActiveNetworkChanged

	// The initial observation is not a transition.
	NetworkInitiallyAvailable
	NetworkInitiallyUnavailable
	NetworkStatusUnknown
	PowerMonitorUnavailable
)

type platformMonitor interface {
	WatchPlatformEvents(context.Context) <-chan PlatformEvent
}

type platformEvents struct {
	events            <-chan PlatformEvent
	log               func(string, string)
	waitingForWakeUp  bool
	waitingForNetwork bool
}

// Return true only when the running tunnel needs to stop.
func (p *platformEvents) receive(event PlatformEvent, ok bool) bool {
	if !ok {
		p.events = nil
		p.waitingForWakeUp, p.waitingForNetwork = false, false
		p.log("warn", "Platform event monitor unavailable · source=platform_monitor")
		return false
	}
	switch event {
	case DeviceGoingToSleep:
		if p.waitingForWakeUp {
			return false
		}
		p.waitingForWakeUp = true
		p.log("info", "Device going to sleep · source=platform_monitor.power")
		return true
	case DeviceWokeUp:
		if !p.waitingForWakeUp {
			return false
		}
		p.waitingForWakeUp = false
		p.log("info", "Device woke up · source=platform_monitor.power")
	case NetworkBecameUnavailable:
		if p.waitingForNetwork {
			return false
		}
		p.waitingForNetwork = true
		p.log("info", "Network became unavailable · source=platform_monitor.network")
		return true
	case NetworkBecameAvailable:
		p.waitingForNetwork = false
		p.log("info", "Network became available · source=platform_monitor.network")
	case ActiveNetworkChanged:
		p.waitingForNetwork = false
		p.log("info", "Active network changed · source=platform_monitor.network")
		return true
	case NetworkInitiallyUnavailable:
		p.waitingForNetwork = true
		p.log("info", "Initial network status: unavailable · source=platform_monitor.network")
	case NetworkInitiallyAvailable:
		p.log("info", "Initial network status: available · source=platform_monitor.network")
	case NetworkStatusUnknown:
		p.waitingForNetwork = false
		p.log("info", "Network status unknown · source=platform_monitor.network")
	case PowerMonitorUnavailable:
		p.log("warn", "System sleep and wake notifications unavailable · source=platform_monitor.power")
	}
	return false
}

func (p *platformEvents) waitingState(resume models.VPNConnectionState) models.VPNConnectionState {
	if p.waitingForWakeUp {
		return models.WaitingForDeviceWakeUp
	}
	if p.waitingForNetwork {
		return models.WaitingForNetwork
	}
	return resume
}

// Wait outside RunTunnel: time offline never consumes the readiness deadline.
func (p *platformEvents) wait(ctx context.Context, delay time.Duration, publish func()) bool {
	var retry <-chan time.Time
	if delay > 0 {
		timer := time.NewTimer(delay)
		defer timer.Stop()
		retry = timer.C
	}
	for {
		publish()
		if !p.waitingForWakeUp && !p.waitingForNetwork && retry == nil {
			select {
			case next, ok := <-p.events:
				p.receive(next, ok)
				continue
			default:
				return ctx.Err() == nil
			}
		}
		select {
		case <-ctx.Done():
			return false
		case <-retry:
			retry = nil
		case next, ok := <-p.events:
			if p.receive(next, ok) {
				retry = nil
			}
		}
	}
}

// Return the event that initiated cleanup, even if another arrives before it finishes.
func (p *platformEvents) run(ctx context.Context, number int, runner TunnelRunner, config vpn.Configuration, update func(models.VPNConnectionSnapshot)) (error, PlatformEvent) {
	attempt, cancel := context.WithCancel(ctx)
	defer cancel()
	done := make(chan error, 1)
	go func() {
		done <- runner.Run(attempt, config, func(snapshot models.VPNConnectionSnapshot) {
			if attempt.Err() == nil {
				update(snapshot)
			}
		})
	}()
	var stopping time.Time
	var cause PlatformEvent
	log := func(level, message string) {
		journal.ForwardSessionLog(ctx, journal.PlatformEntry(level, "TUN", message))
	}
	finish := func(err error) (error, PlatformEvent) {
		if stopping.IsZero() {
			return err, 0
		}
		level, result := "info", "VPN tunnel stop completed; cleanup confirmed"
		if err != nil {
			level, result = "warn", "VPN tunnel stop returned an error; cleanup unconfirmed"
			if failure, ok := errors.AsType[*models.AppError](err); ok {
				result += fmt.Sprintf(" · code=%s", models.PublicErrorCode(failure.Code))
			}
		}
		log(level, fmt.Sprintf("%s · attempt=%d · elapsed_ms=%d", result, number, time.Since(stopping).Milliseconds()))
		return err, cause
	}
	for {
		select {
		case err := <-done:
			return finish(err)
		case next, ok := <-p.events:
			if p.receive(next, ok) && stopping.IsZero() && ctx.Err() == nil {
				reason := "active_network_changed"
				switch next {
				case NetworkBecameUnavailable:
					reason = "network_unavailable"
				case DeviceGoingToSleep:
					reason = "device_sleep"
				}
				log("info", fmt.Sprintf("VPN tunnel stop requested; waiting for cleanup · attempt=%d · reason=%s", number, reason))
				stopping = time.Now()
				cause = next
				cancel()
				// Keep recording platform events until cleanup finishes.
			}
		case <-ctx.Done():
			return finish(<-done)
		}
	}
}
