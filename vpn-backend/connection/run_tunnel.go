package connection

import (
	"context"
	"errors"
	"time"

	"tungo-app/vpn-backend/failure"
	"tungo-app/vpn-backend/journal"
	"tungo/vpn"
)

// RunTunnel adapts the library's snapshots to the application's connection state.
func RunTunnel(ctx context.Context, config vpn.Configuration, update func(Snapshot), options vpn.Options) error {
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
				return failure.New("cleanup", "Не удалось полностью восстановить сеть.")
			}
			if pendingError != nil {
				return pendingError
			}
			var safe *failure.Error
			if errors.As(err, &safe) {
				return safe
			}
			if err != nil {
				return failure.New("connection", "Сетевой процесс завершился с ошибкой.")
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
				pendingError = failure.New("connection_timeout", "VPN не подключился за 45 секунд. Причина сбоя в журнале.")
				cancel()
			}
			switch current.State {
			case "connecting", "connected", "reconnecting":
				stats := current.Stats
				update(Snapshot{State: current.State, Addresses: current.Addresses, Stats: Stats{stats.RXBytesTotal, stats.TXBytesTotal, stats.RXRate, stats.TXRate, current.Elapsed}})
			}
		}
	}
}
