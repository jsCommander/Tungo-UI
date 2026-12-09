package connection

import (
	"context"
	"slices"

	"tungo-app/vpn-backend/failure"
	"tungo-app/vpn-backend/journal"
	"tungo-app/vpn-backend/routing"
)

type appRoutingSession interface{ SupportsAppRouting() bool }
type routingContextKey struct{}

// SessionRouting returns the session's immutable selection, not live settings.
func SessionRouting(ctx context.Context) routing.Settings {
	settings, _ := ctx.Value(routingContextKey{}).(routing.Settings)
	return settings.Clone()
}

func (s *Controller) routingSupported() bool {
	platform, ok := s.session.(appRoutingSession)
	return ok && platform.SupportsAppRouting()
}

func (s *Controller) routingView() routing.View {
	v := routing.View{Supported: s.routingSupported(), Settings: s.routes.Settings(), Preset: []routing.App{}, AppliedRevision: s.routingApplied}
	if v.Supported {
		v.Preset = routing.Preset()
		if err := s.routes.Failure(); err != nil {
			v.Error = err.Error()
		}
	}
	v.Pending = s.cancel != nil && (s.routingRestart != "" || !slices.Equal(s.routingSession.ExcludedPackages(), v.Settings.ExcludedPackages()))
	return v
}

// SaveRouting persists first, then replaces an active tunnel after cleanup.
// Edits made during cleanup coalesce into the next tunnel.
func (s *Controller) SaveRouting(settings routing.Settings, reset bool) error {
	s.mu.Lock()
	defer func() {
		s.mu.Unlock()
		s.changed()
	}()
	if !s.routingSupported() {
		return failure.New("routing_unsupported", "Разделение по приложениям доступно только на Android.")
	}
	current := s.routes.Settings()
	if settings.Revision != current.Revision {
		return failure.New("routing_conflict", "Маршрутизация уже изменилась. Обновите экран и повторите выбор.")
	}
	if err := s.routes.Failure(); err != nil && !reset {
		return err
	}
	if reset {
		settings = routing.Default()
		settings.Revision = current.Revision
	}
	next, err := routing.Normalize(settings)
	if err != nil {
		return err
	}
	if next.Revision == 1<<63-1 {
		return failure.New("routing_revision", "Достигнут предел ревизий маршрутизации. Настройки не изменены.")
	}
	next.Revision++
	if err := s.routes.Save(next); err != nil {
		return err
	}
	s.journal.Append(journal.NewEntry("info", "Настройки маршрутизации сохранены"))
	if s.cancel != nil && !slices.Equal(s.routingSession.ExcludedPackages(), next.ExcludedPackages()) && (s.snapshot.State != "disconnecting" || s.routingRestart != "") {
		s.routingRestart = s.snapshot.ProfileID
		if s.snapshot.State != "disconnecting" {
			s.logProfile("info", "Применяем маршрутизацию: автоматическое переподключение VPN", s.snapshot.ProfileID, s.snapshot.SessionID)
			s.setState("disconnecting")
			s.cancel()
		}
	}
	return nil
}

func (s *Controller) Reconnect() error {
	s.mu.Lock()
	if !s.routingSupported() || s.cancel == nil || s.snapshot.State == "disconnecting" {
		s.mu.Unlock()
		return failure.New("routing_inactive", "Для применения правил подключите VPN заново.")
	}
	id := s.snapshot.ProfileID
	s.mu.Unlock()
	s.Close()
	return s.Connect(id)
}
