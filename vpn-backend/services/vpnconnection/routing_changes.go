package vpnconnection

import (
	"context"
	"slices"

	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
	"tungo-app/vpn-backend/services/routing"
)

type appRoutingSession interface{ SupportsAppRouting() bool }
type routingContextKey struct{}

// SessionRouting returns the session's immutable selection, not live settings.
func SessionRouting(ctx context.Context) models.AppRoutingSettings {
	settings, _ := ctx.Value(routingContextKey{}).(models.AppRoutingSettings)
	return routing.Clone(settings)
}

func (s *VPNConnectionManager) routingSupported() bool {
	platform, ok := s.session.(appRoutingSession)
	return ok && platform.SupportsAppRouting()
}

func (s *VPNConnectionManager) RoutingView() models.AppRoutingView {
	s.mu.Lock()
	defer s.mu.Unlock()
	v := models.AppRoutingView{Supported: s.routingSupported(), Settings: s.routes.Settings(), Preset: []models.RoutingApp{}, AppliedRevision: s.routingApplied}
	if v.Supported {
		v.Preset = routing.Preset()
		if err := s.routes.Failure(); err != nil {
			v.Error = err.Error()
		}
	}
	v.Pending = s.cancel != nil && (s.routingRestart != "" || !slices.Equal(routing.ExcludedPackages(s.routingSession, routing.Preset()), routing.ExcludedPackages(v.Settings, routing.Preset())))
	return v
}

// SaveRouting persists first, then replaces an active tunnel after cleanup.
// Edits made during cleanup coalesce into the next tunnel.
func (s *VPNConnectionManager) SaveRouting(settings models.AppRoutingSettings, reset bool) error {
	s.mu.Lock()
	defer func() {
		s.mu.Unlock()
		s.changed()
	}()
	if !s.routingSupported() {
		return models.NewError("routing_unsupported", "Разделение по приложениям доступно только на Android.")
	}
	current := s.routes.Settings()
	if settings.Revision != current.Revision {
		return models.NewError("routing_conflict", "Маршрутизация уже изменилась. Обновите экран и повторите выбор.")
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
		return models.NewError("routing_revision", "Достигнут предел ревизий маршрутизации. Настройки не изменены.")
	}
	next.Revision++
	if err := s.routes.Save(next); err != nil {
		return err
	}
	entry := journal.NewEntry("info", "Настройки маршрутизации сохранены")
	entry.Component, entry.SessionID = "ROUTING", s.snapshot.SessionID
	s.journal.Append(entry)
	if s.cancel != nil && !slices.Equal(routing.ExcludedPackages(s.routingSession, routing.Preset()), routing.ExcludedPackages(next, routing.Preset())) && (s.snapshot.State != "disconnecting" || s.routingRestart != "") {
		s.routingRestart = s.snapshot.ProfileID
		if s.snapshot.State != "disconnecting" {
			s.logProfile("info", "Применяем маршрутизацию: автоматическое переподключение VPN", s.snapshot.ProfileID, s.snapshot.SessionID)
			s.setState("disconnecting")
			s.cancel()
		}
	}
	return nil
}

func (s *VPNConnectionManager) Reconnect() error {
	s.mu.Lock()
	if !s.routingSupported() || s.cancel == nil || s.snapshot.State == "disconnecting" {
		s.mu.Unlock()
		return models.NewError("routing_inactive", "Для применения правил подключите VPN заново.")
	}
	id := s.snapshot.ProfileID
	s.mu.Unlock()
	s.Close()
	return s.Connect(id)
}
