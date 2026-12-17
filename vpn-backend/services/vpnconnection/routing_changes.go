package vpnconnection

import (
	"context"
	"errors"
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
	}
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
	if !s.routingSupported() {
		return false
	}
	preset := routing.Preset()
	return !slices.Equal(routing.ExcludedPackages(s.routingSession, preset), routing.ExcludedPackages(next, preset))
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
	next, err := routing.Normalize(settings)
	if err != nil {
		return err
	}
	if !reset && !s.routingSupported() && (next.RUPreset != current.RUPreset ||
		!slices.Equal(next.BypassPackages, current.BypassPackages) || !slices.Equal(next.VPNPackages, current.VPNPackages)) {
		return models.NewError("routing_unsupported", "per-app routing is not supported on this platform")
	}
	if next.Revision == 1<<63-1 {
		return models.NewError("routing_revision", "routing version limit reached; settings unchanged")
	}
	next.Revision++
	if err := s.routes.Save(next); err != nil {
		return err
	}
	entry := journal.NewEntry("info", "Routing settings saved")
	entry.Component, entry.SessionID = "ROUTING", s.snapshot.SessionID
	s.journal.Append(entry)
	if s.cancel != nil && s.routingDiffers(next) && (s.snapshot.State != "disconnecting" || s.routingRestart != "") {
		s.routingRestart = s.snapshot.ProfileID
		if s.snapshot.State != "disconnecting" {
			s.logProfile("info", "Reconnecting VPN to apply routing settings", s.snapshot.ProfileID, s.snapshot.SessionID)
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
		return models.NewError("routing_inactive", "cannot apply routing to an inactive VPN session")
	}
	id := s.snapshot.ProfileID
	s.mu.Unlock()
	s.Close()
	return s.Connect(id)
}
