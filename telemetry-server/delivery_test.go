package main

import (
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"tungo-app/internal/errorreport"
	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/httpapi"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
)

// Keep the full application path, including the production URL, but restrict
// the test process to the local TLS collector. No DNS or public traffic.
type loopback struct{ server *httptest.Server }

func (l loopback) RoundTrip(req *http.Request) (*http.Response, error) {
	if req.URL.String() != "https://tungo-ui.ru/api/v1/errors" || req.Header.Get("Authorization") != "" {
		return nil, errors.New("unexpected request")
	}
	copy := req.Clone(req.Context())
	copy.URL.Host = l.server.Listener.Addr().String()
	copy.Host = copy.URL.Host
	return l.server.Client().Transport.RoundTrip(copy)
}

func TestApplicationToCollector(t *testing.T) {
	store, err := openStore(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer store.Close()
	srv := httptest.NewTLSServer(&collector{db: store})
	defer srv.Close()
	old := http.DefaultTransport
	http.DefaultTransport = loopback{srv}
	defer func() { http.DefaultTransport = old }()
	db, err := database.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	app, err := httpapi.NewApplication(db, nil, false)
	if err != nil {
		t.Fatal(err)
	}
	defer func() {
		if app != nil {
			app.Close()
		}
	}()
	app.RecordPlatformEvent(journal.NewEntry("error", "while disabled"))
	prefs := app.View().Settings
	if job, err := db.NextIncident(t.Context()); err != nil || job.ID != 0 || prefs.TelemetryEnabled() {
		t.Fatal("Reports must be off by default", err)
	}
	enabled := true
	prefs.ErrorTelemetryEnabled = &enabled
	app.Execute("set_settings", httpapi.Arguments{Settings: &prefs})
	app.Execute("record_events", httpapi.Arguments{Events: []models.ClientEvent{
		{ID: "start", Code: "app_opened", Detail: "version=0.4.11"},
		{ID: "test", Code: "engine_error", Detail: "type=2 file=ui_test.gd line=24 function=_ready"},
	}})
	app.RecordPlatformEvent(journal.NewEntry("warn", "private text"))
	deadline := time.After(16 * time.Second)
	restarted := false
	for {
		select {
		case <-deadline:
			t.Fatal("No delivery confirmation")
		case <-app.Changes():
			state, err := db.NextDelivery(t.Context())
			if err != nil {
				t.Fatal(err)
			}
			// A new error wakes preparation only. Restarting the service
			// initiates a delivery pass without waiting a full minute.
			if !restarted {
				if state.ReportID == "" {
					continue
				}
				app.Close()
				app, err = httpapi.NewApplication(db, nil, false)
				if err != nil {
					t.Fatal(err)
				}
				restarted = true
				continue
			}
			if state.ReportID != "" {
				continue
			}
			var data string
			if err := store.QueryRow("SELECT payload FROM error_reports").Scan(&data); err != nil {
				t.Fatal(err)
			}
			var report errorreport.Report
			if err := json.Unmarshal([]byte(data), &report); err != nil {
				t.Fatal(err)
			}
			if !report.Valid() || report.AppVersion != "0.4.11" || !strings.Contains(data, "ui_test.gd") || strings.Contains(data, "private text") {
				t.Fatal("Incorrect report")
			}
			for _, entry := range report.Logs {
				if entry.Level == "error" && entry.Source != "UI" {
					t.Fatal("Reported an error from before consent")
				}
			}
			t.Logf("Confirmed report %s: %d events, UI %s, HTTP 204", report.ID, len(report.Logs), report.AppVersion)
			return
		}
	}
}
