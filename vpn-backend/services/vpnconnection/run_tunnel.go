package vpnconnection

import (
	"context"
	"errors"
	"time"

	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
	"tungo/vpn"
)

// RunTunnel adapts the library's snapshots to the application's connection state.
func RunTunnel(ctx context.Context, config vpn.Configuration, update func(models.VPNConnectionSnapshot), options vpn.Options) error {
	stopLogs := journal.CaptureCoreLogs(ctx)
	defer stopLogs()
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	c, err := vpn.New(config, options)
	if err != nil {
		return err
	}
	if err := c.Start(ctx); err != nil {
		return err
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
			if errors.Is(err, vpn.ErrCleanupFailed) {
				return models.NewError("cleanup", "Не удалось полностью восстановить сеть.")
			}
			if pendingError != nil {
				return pendingError
			}
			var safe *models.AppError
			if errors.As(err, &safe) {
				return safe
			}
			if err != nil {
				return models.NewError("connection", "Сетевой процесс завершился с ошибкой.")
			}
			return nil
		case <-t.C:
			current := c.Snapshot()
			ready := current.State == "connected"
			if wasReady && !ready {
				waiting = time.Now()
			}
			wasReady = ready
			if !ready && ctx.Err() == nil && time.Since(waiting) > 45*time.Second {
				pendingError = models.NewError("connection_timeout", "VPN не подключился за 45 секунд. Причина сбоя в журнале.")
				cancel()
			}
			switch current.State {
			case "connecting", "connected", "reconnecting":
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
