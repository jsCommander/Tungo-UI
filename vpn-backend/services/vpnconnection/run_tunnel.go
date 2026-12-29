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

// RunTunnel adapts the library's snapshots to the application's connection state.
func RunTunnel(ctx context.Context, config vpn.Configuration, update func(models.VPNConnectionSnapshot), options vpn.Options) error {
	stopLogs := journal.CaptureCoreLogs(ctx)
	defer stopLogs()
	logTunnel := func(level, message string) {
		journal.ForwardSessionLog(ctx, journal.PlatformEntry(level, "TUN", message))
	}
	logTunnel("info", "VPN engine initialization started")
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	c, err := vpn.New(config, options)
	if err != nil {
		logTunnel("warn", "VPN engine initialization failed · reason="+journal.ErrorMessage(err))
		return tunnelFailure(err)
	}
	if err := c.Start(ctx); err != nil {
		logTunnel("warn", "VPN engine start failed · reason="+journal.ErrorMessage(err))
		return tunnelFailure(err)
	}
	done := make(chan error, 1)
	go func() { done <- c.Wait(context.Background()) }()
	t := time.NewTicker(250 * time.Millisecond)
	defer t.Stop()
	waiting := time.Now()
	wasReady := false
	var pendingError error
	for {
		select {
		case err := <-done:
			switch {
			case errors.Is(err, vpn.ErrCleanupFailed):
				logTunnel("warn", "VPN engine cleanup failed · reason="+journal.ErrorMessage(err))
			case errors.Is(err, vpn.ErrTunSetupFailed):
				logTunnel("warn", "TUN setup failed · reason="+journal.ErrorMessage(err))
			case err != nil && ctx.Err() == nil:
				logTunnel("warn", fmt.Sprintf("VPN engine stopped · readiness_observed=%t · reason=%s", wasReady, journal.ErrorMessage(err)))
			default:
				logTunnel("info", fmt.Sprintf("VPN engine finished · readiness_observed=%t · cancelled=%t", wasReady, ctx.Err() != nil))
			}
			if pendingError != nil && !errors.Is(err, vpn.ErrCleanupFailed) {
				return pendingError
			}
			return tunnelFailure(err)
		case <-t.C:
			current := c.Snapshot()
			ready := current.State == "connected"
			if ready && !wasReady {
				wasReady = true
				logTunnel("info", fmt.Sprintf("VPN engine confirmed tunnel ready · elapsed_ms=%d", time.Since(waiting).Milliseconds()))
			}
			if !wasReady && ctx.Err() == nil && time.Since(waiting) > 45*time.Second {
				pendingError = models.NewError("connection_timeout", "VPN did not become ready within 45 seconds")
				cancel()
				logTunnel("warn", "VPN readiness deadline expired · timeout_ms=45000")
			}
			switch current.State {
			case "connecting", "connected":
				stats := current.Stats
				update(models.VPNConnectionSnapshot{
					State:     models.VPNConnectionState(current.State),
					Addresses: current.Addresses,
					Stats: models.VPNConnectionStats{
						RXBytes: stats.RXBytesTotal,
						TXBytes: stats.TXBytesTotal,
						RXRate:  stats.RXRate,
						TXRate:  stats.TXRate,
						Elapsed: current.Elapsed,
					},
				})
			}
		}
	}
}

func tunnelFailure(err error) error {
	var safe *models.AppError
	switch {
	case err == nil:
		return nil
	case errors.Is(err, vpn.ErrCleanupFailed):
		return models.NewError("cleanup", "VPN network cleanup failed")
	case errors.As(err, &safe):
		return safe
	case errors.Is(err, vpn.ErrInvalidConfiguration):
		return models.NewError("configuration", "VPN configuration validation failed")
	case errors.Is(err, vpn.ErrTunSetupFailed):
		return models.NewError("core_tun_setup", "VPN core tunnel setup failed")
	case errors.Is(err, vpn.ErrBusy):
		return models.NewError("core_busy", "another TunGo core session is active")
	default:
		return models.NewError("connection", "VPN session failed")
	}
}
