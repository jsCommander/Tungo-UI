package main

import (
	"context"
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
	"tungo-app/vpn-backend/services/events"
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
	start := func() (*httpapi.Application, <-chan []byte, context.CancelFunc) {
		ctx, cancel := context.WithCancel(t.Context())
		bus := events.New(ctx, "test")
		app, err := httpapi.NewApplication(db, nil, false, bus)
		if err != nil {
			cancel()
			t.Fatal(err)
		}
		go bus.Run()
		bus.Ready()
		stream, _ := bus.Subscribe(ctx)
		return app, stream, cancel
	}
	app, stream, cancel := start()
	defer func() {
		cancel()
		if app != nil {
			app.Close()
		}
	}()
	var prefs models.AppSettings
	app.Execute("record_events", httpapi.Arguments{Events: []models.ClientEvent{
		{ID: "start", Code: "app_opened", Detail: "version=0.4.11"},
		{ID: "test", Code: "engine_error", Detail: "type=2 file=ui_test.gd line=24 function=_ready"},
	}})
	trace := "VpnService.establish: net.OpError 11:26:58.460\n" + strings.Repeat("  at example.run (/data/source/module.go:42)\n", 50)
	app.RecordPlatformEvent(journal.NewEntry("warn", trace))
	app.RecordPlatformEvent(journal.NewEntry("error", "while disabled"))
	deadline := time.After(16 * time.Second)
	restarted := false
	for {
		select {
		case <-deadline:
			t.Fatal("No delivery confirmation")
		case raw, open := <-stream:
			var msg struct {
				Event string
				Data  json.RawMessage
			}
			if !open || json.Unmarshal(raw, &msg) != nil {
				t.Fatal("Report subscription failed")
			}
			if msg.Event == "settings" && !restarted {
				if json.Unmarshal(msg.Data, &prefs) != nil || prefs.TelemetryEnabled() {
					t.Fatal("Delivery must be off by default")
				}
			}
			if msg.Event != "reports" {
				continue
			}
			var counts models.ReportCounts
			if json.Unmarshal(msg.Data, &counts) != nil {
				t.Fatal("Invalid report counters")
			}
			if !restarted {
				if counts.Pending == 0 {
					continue
				}
				cancel()
				app.Close()
				var received int
				if err := store.QueryRow("SELECT count(*) FROM error_reports").Scan(&received); err != nil || received != 0 || counts.Pending != 1 || counts.Delivered != 0 {
					t.Fatal("Expected one local report and no upload", counts, received, err)
				}
				app, stream, cancel = start()
				restarted = true
				enabled := true
				prefs.ErrorTelemetryEnabled = &enabled
				app.Execute("set_settings", httpapi.Arguments{Settings: &prefs})
				continue
			}
			if counts.Delivered == 0 {
				continue
			}
			if counts.Pending != 0 || counts.Delivered != 1 {
				t.Fatal("Unexpected counters after opt-in", counts)
			}
			var data string
			if err := store.QueryRow("SELECT payload FROM error_reports").Scan(&data); err != nil {
				t.Fatal(err)
			}
			var report errorreport.Report
			if err := json.Unmarshal([]byte(data), &report); err != nil {
				t.Fatal(err)
			}
			hasTrace := false
			for _, entry := range report.Logs {
				hasTrace = hasTrace || entry.Message == trace
			}
			if !report.Valid() || report.AppVersion != "0.4.11" || !strings.Contains(data, "ui_test.gd") || !hasTrace {
				t.Fatal("Incorrect report")
			}
			foundPlatformError := false
			for _, entry := range report.Logs {
				if entry.Level == "error" && entry.Source != "UI" {
					foundPlatformError = true
				}
			}
			if !foundPlatformError {
				t.Fatal("Missing locally collected platform error")
			}
			t.Logf("Confirmed report %s: %d events, UI %s, HTTP 204", report.ID, len(report.Logs), report.AppVersion)
			return
		}
	}
}
