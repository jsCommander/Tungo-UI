package httpapi

import (
	"fmt"
	"net/http"
	"strconv"
	"time"

	"tungo-app/vpn-backend/services/journal"
)

func (s *Server) serveRoute(routes *http.ServeMux, w http.ResponseWriter, r *http.Request) {
	_, pattern := routes.Handler(r)
	switch pattern {
	case "GET /state", "POST /profiles", "PATCH /profiles/{id}", "DELETE /profiles/{id}", "POST /connect", "POST /disconnect",
		"PUT /settings", "PUT /routing", "POST /routing/apply", "POST /shutdown", "GET /sessions":
	default:
		// Journal reads and event batches must not create diagnostic updates.
		// The WebSocket upgrade also needs the raw writer.
		routes.ServeHTTP(w, r)
		return
	}
	start := time.Now()
	before := journal.NewEntry("debug", "Request received: "+pattern)
	before.Component = "HTTP"
	before.RequestID = strconv.FormatUint(s.requestID.Add(1), 10)
	response := &statusResponse{ResponseWriter: w, status: http.StatusOK}
	routes.ServeHTTP(response, r)
	level := "debug"
	if response.status >= 500 {
		level = "error"
	}
	message := fmt.Sprintf("Request completed: %s · HTTP %d · %d ms",
		pattern, response.status, time.Since(start).Milliseconds())
	if response.errorCode != "" {
		message += " · code: " + response.errorCode
	}
	after := journal.NewEntry(level, message)
	after.Component, after.RequestID = before.Component, before.RequestID
	s.app.journal.RecordDiagnostics(before, after)
	s.app.notify()
}

type statusResponse struct {
	http.ResponseWriter
	status    int
	errorCode string
	bodyErr   error
}

func (w *statusResponse) WriteHeader(status int) {
	w.status = status
	w.ResponseWriter.WriteHeader(status)
}

func (w *statusResponse) Write(body []byte) (int, error) {
	n, err := w.ResponseWriter.Write(body)
	if err != nil && w.bodyErr == nil {
		w.bodyErr = err
	}
	return n, err
}
