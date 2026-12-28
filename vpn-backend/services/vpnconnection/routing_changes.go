package vpnconnection

import (
	"context"
	"errors"

	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
	"tungo-app/vpn-backend/services/routing"
)

type appRoutingSession interface{ SupportsAppRouting() bool }
type routingContextKey struct{}

// SessionRouting returns the session's immutable selection, not live settings.
func SessionRouting(ctx context.Context) models.AppRoutingSettings {
	settings, _ := ctx.Value(routingContextKey{}).(models.AppRoutingSettings)
	return settings
}

func (s *VPNConnectionManager) routingSupported() bool {
	platform, ok := s.session.(appRoutingSession)
	return ok && platform.SupportsAppRouting()
}

func (s *VPNConnectionManager) RoutingView() models.AppRoutingView {
	s.mu.Lock()
	defer s.mu.Unlock()
	v := models.AppRoutingView{Supported: s.routingSupported(), Settings: s.routes.Settings(), AppliedRevision: s.routingApplied}
	if err := s.routes.Failure(); err != nil {
		var failure *models.AppError
		if errors.As(err, &failure) {
			v.Error = failure.CodeOnly()
		} else {
			public := models.PublicErrorCode("routing_storage")
			v.Error = &public
		}
	}
	v.Pending = s.cancel != nil && (s.routingRestart != "" || v.Error == nil && s.routingDiffers(v.Settings))
	return v
}

func (s *VPNConnectionManager) routingDiffers(next models.AppRoutingSettings) bool {
	if s.routingSession.IPRoutePreset != next.IPRoutePreset {
		return true
	}
	return s.routingSupported() && s.routingSession.RUPreset != next.RUPreset
}

// SaveRouting persists first, then replaces an active tunnel after cleanup.
// Edits made during cleanup coalesce into the next tunnel.
func (s *VPNConnectionManager) SaveRouting(settings models.AppRoutingSettings, reset bool) error {
	s.mu.Lock()
	defer func() {
		s.mu.Unlock()
		s.changed()
	}()
	current := s.routes.Settings()
	if settings.Revision != current.Revision {
		return models.NewError("routing_conflict", "routing revision does not match")
	}
	if err := s.routes.Failure(); err != nil && !reset {
		return err
	}
	if reset {
		settings = routing.Default()
		settings.Revision = current.Revision
	}
	if err := routing.Validate(settings); err != nil {
		return err
	}
	if !reset && !s.routingSupported() && settings.RUPreset != current.RUPreset {
		return models.NewError("routing_unsupported", "per-app routing is not supported on this platform")
	}
	if settings.Revision == 1<<63-1 {
		return models.NewError("routing_revision", "routing version limit reached; settings unchanged")
	}
	settings.Revision++
	if err := s.routes.Save(settings); err != nil {
		return err
	}
	entry := journal.NewEntry("info", "Routing settings saved")
	entry.Component, entry.SessionID = "ROUTING", s.snapshot.SessionID
	s.journal.Append(entry)
	if s.cancel != nil && s.snapshot.State != models.Disconnecting && s.routingDiffers(settings) {
		s.restartForRoutingLocked()
	}
	return nil
}

func (s *VPNConnectionManager) Reconnect() error {
	s.mu.Lock()
	defer s.changed()
	defer s.mu.Unlock()
	if !s.routingSupported() || s.cancel == nil || s.snapshot.State == models.Disconnecting {
		return models.NewError("routing_inactive", "cannot apply routing to an inactive VPN session")
	}
	if s.snapshot.State != models.Restarting {
		s.restartForRoutingLocked()
	}
	return nil
}

func (s *VPNConnectionManager) restartForRoutingLocked() {
	if s.routingRestart != "" {
		return
	}
	s.routingRestart = s.snapshot.ProfileID
	s.logProfile("info", "Restarting VPN tunnel to apply routing settings", s.snapshot.ProfileID, s.snapshot.SessionID)
	s.setState(models.Restarting)
	s.cancel()
}
