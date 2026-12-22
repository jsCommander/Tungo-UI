package httpapi

import (
	"context"
	"errors"
	"net/http"
	"time"

	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
)

type TunnelServiceSetup interface {
	TunnelServiceStatus() (models.TunnelServiceStatus, error)
	InstallTunnelService(context.Context) error
}

// ConfigureTunnelService is called before the server starts, only on desktop
// variants with an explicitly installable tunnel service.
func (s *Server) ConfigureTunnelService(setup TunnelServiceSetup) {
	s.tunnelService = setup
}

func (s *Server) tunnelServiceStatus(w http.ResponseWriter, _ *http.Request) {
	status, err := s.tunnelService.TunnelServiceStatus()
	if err != nil {
		s.tunnelServiceError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, models.TunnelServiceView{Status: status})
}

func (s *Server) installTunnelService(w http.ResponseWriter, r *http.Request) {
	if !s.tunnelServiceInstall.TryLock() {
		writeError(w, http.StatusConflict, "helper_busy")
		return
	}
	defer s.tunnelServiceInstall.Unlock()
	// Authorization may wait for a person longer than an ordinary API request.
	if err := http.NewResponseController(w).SetWriteDeadline(time.Now().Add(130 * time.Second)); err != nil {
		writeError(w, http.StatusInternalServerError, "macos_service_install")
		return
	}
	if err := s.tunnelService.InstallTunnelService(r.Context()); err != nil {
		s.tunnelServiceError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, models.TunnelServiceView{Status: models.TunnelServiceReady})
}

func (s *Server) tunnelServiceError(w http.ResponseWriter, err error) {
	var failure *models.AppError
	if !errors.As(err, &failure) {
		failure = models.NewError("macos_service_install", "Could not configure the tunnel service")
	}
	if failure.Code == "macos_service_cancelled" {
		writeError(w, http.StatusConflict, failure.Code)
		return
	}
	entry := journal.NewEntry("warn", failure.Message)
	entry.Component = "CONNECTION"
	s.app.journal.Append(entry)
	s.app.notify()
	writeError(w, http.StatusServiceUnavailable, failure.Code)
}
