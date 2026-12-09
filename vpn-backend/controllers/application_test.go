package controllers_test

import (
	"context"
	"crypto/ecdh"
	"encoding/base64"
	"encoding/json"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"tungo-app/vpn-backend/controllers"
	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/vpnconnection"
	"tungo/vpn"
)

func newApplication(t *testing.T, runner vpnconnection.TunnelRunner, test bool) *controllers.Application {
	t.Helper()
	db, err := database.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	app, err := controllers.New(db, runner, test)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(app.Close)
	return app
}

func fixture(t *testing.T) string {
	t.Helper()
	private := make([]byte, 32)
	private[0] = 7
	key, err := ecdh.X25519().NewPrivateKey(private)
	if err != nil {
		t.Fatal(err)
	}
	public := base64.StdEncoding.EncodeToString(key.PublicKey().Bytes())
	return `{"ClientID":1,"Protocol":"wss","ClientPrivateKey":"` + base64.StdEncoding.EncodeToString(private) +
		`","ClientPublicKey":"` + public + `","X25519PublicKey":"` + public +
		`","WSSettings":{"TunName":"tun0","Server":{"Domain":"example.invalid"},"Port":443,"IPv4Subnet":"10.42.0.0/24","DialTimeout":"5s"}}`
}

func requireFailure(t *testing.T, result controllers.Result, code string) {
	t.Helper()
	safe, ok := result.Value.(*models.AppError)
	if result.Status != "failed" || !ok || safe.Code != code || result.Shutdown {
		t.Fatalf("expected safe %s error, got %#v", code, result)
	}
}

func TestCommandsComposeServicesWithoutTransport(t *testing.T) {
	app := newApplication(t, nil, true)
	imported := app.Execute("import_profile", controllers.Arguments{Name: "Fixture", Content: fixture(t)})
	if imported.Status != "ok" {
		t.Fatal("profile import rejected", imported.Value)
	}
	view := app.View()
	if len(view.Profiles) != 1 || view.Settings.ThemeMode != "system" || view.Snapshot.State != models.Disconnected {
		t.Fatal("service state not composed")
	}
	id := view.Profiles[0].ID
	requireFailure(t, app.Execute("connect", controllers.Arguments{ProfileID: id}), "test_profile")
	requireFailure(t, app.Execute("apply_routing", controllers.Arguments{}), "test_profile")
	events := controllers.Arguments{Events: []models.ClientEvent{{ID: "event-1", Code: "app_opened"}}}
	for range 2 {
		if result := app.Execute("record_events", events); result.Status != "ok" {
			t.Fatal("event rejected", result.Value)
		}
	}
	result := app.Execute("query_logs", controllers.Arguments{Query: models.LogQuery{Source: "UI"}})
	page, ok := result.Value.(models.LogPage)
	if result.Status != "ok" || !ok || len(page.Entries) != 1 || page.Entries[0].ClientID != "event-1" {
		t.Fatal("safe event deduplication changed")
	}
	requireFailure(t, app.Execute("record_events", controllers.Arguments{Events: make([]models.ClientEvent, 33)}), "journal_event")
	requireFailure(t, app.Execute("record_events", controllers.Arguments{Events: []models.ClientEvent{{ID: "unsafe", Code: "private-payload"}}}), "journal_event")
	requireFailure(t, app.Execute("set_settings", controllers.Arguments{}), "settings_invalid")
	requireFailure(t, app.Execute("set_routing", controllers.Arguments{}), "routing_invalid")
	requireFailure(t, app.Execute("unknown-private-command", controllers.Arguments{}), "command")

	next := view.Settings
	next.ThemeMode = "dark"
	next.SelectedProfileID = id
	result = app.Execute("set_settings", controllers.Arguments{Settings: &next})
	if result.Status != "ok" || app.View().Settings.ThemeMode != "dark" {
		t.Fatal("saved preferences missing from view")
	}
	requireFailure(t, app.Execute("set_settings", controllers.Arguments{Settings: &next}), "settings_conflict")
	result = app.Execute("get_sessions", controllers.Arguments{})
	history, ok := result.Value.([]models.VPNSessionRecord)
	if result.Status != "ok" || !ok || len(history) != 0 {
		t.Fatal("test commands started a network session")
	}
	result = app.Execute("get_view", controllers.Arguments{})
	if _, ok := result.Value.(models.AppView); result.Status != "ok" || !ok {
		t.Fatal("controller returned a transport-specific view")
	}
	raw, err := json.Marshal(result.Value)
	if err != nil || strings.Contains(string(raw), "ClientPrivateKey") || strings.Contains(string(raw), "X25519PublicKey") {
		t.Fatal("configuration escaped into application view", err)
	}
	select {
	case <-app.Changes():
	default:
		t.Fatal("adapter cannot observe service changes")
	}
	if app.Execute("delete_profile", controllers.Arguments{ProfileID: id}).Status != "ok" || len(app.View().Profiles) != 0 {
		t.Fatal("profile deletion failed")
	}
	if app.Execute("clear_logs", controllers.Arguments{}).Status != "ok" || len(app.View().Logs) != 0 {
		t.Fatal("journal clear failed")
	}
	app.Close()
	requireFailure(t, app.Execute("get_view", controllers.Arguments{}), "closing")
}

func TestCommandsFromMultipleAdaptersAreSerialized(t *testing.T) {
	app := newApplication(t, nil, true)
	next := app.View().Settings
	next.ThemeMode = "dark"
	var saved atomic.Int32
	var wg sync.WaitGroup
	for range 12 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			result := app.Execute("set_settings", controllers.Arguments{Settings: &next})
			if result.Status == "ok" {
				saved.Add(1)
			} else {
				requireFailure(t, result, "settings_conflict")
			}
			_ = app.View()
		}()
	}
	wg.Wait()
	if saved.Load() != 1 || app.View().Settings.Revision != 1 {
		t.Fatal("concurrent stale settings changed confirmed revision")
	}
}

func TestFailedEventBatchNotifiesAboutAlreadyCommittedEvents(t *testing.T) {
	app := newApplication(t, nil, true)
	requireFailure(t, app.Execute("record_events", controllers.Arguments{
		Events: []models.ClientEvent{
			{ID: "committed-event", Code: "app_opened"},
			{ID: "rejected-event", Code: "unsafe-payload"},
		},
	}), "journal_event")
	select {
	case <-app.Changes():
	default:
		t.Fatal("failed command hid an already committed event from adapters")
	}
	page := app.Execute("query_logs", controllers.Arguments{Query: models.LogQuery{Source: "UI"}})
	entries, ok := page.Value.(models.LogPage)
	if !ok || len(entries.Entries) != 1 || entries.Entries[0].ClientID != "committed-event" {
		t.Fatal("batch changed the existing per-event confirmation contract")
	}
}

type fakeRunner struct {
	started chan struct{}
	err     error
}

func (r fakeRunner) Run(ctx context.Context, _ vpn.Configuration, update func(models.VPNConnectionSnapshot)) error {
	update(models.VPNConnectionSnapshot{State: models.Connected})
	close(r.started)
	<-ctx.Done()
	return r.err
}

func TestActiveProfileAndShutdownCleanupAreCoordinated(t *testing.T) {
	for _, cleanupFailure := range []bool{false, true} {
		t.Run(map[bool]string{false: "clean", true: "cleanup_failure"}[cleanupFailure], func(t *testing.T) {
			runner := fakeRunner{started: make(chan struct{})}
			if cleanupFailure {
				runner.err = models.NewError("cleanup", "Не удалось восстановить DNS")
			}
			app := newApplication(t, runner, false)
			if app.Execute("import_profile", controllers.Arguments{Name: "Fixture", Content: fixture(t)}).Status != "ok" {
				t.Fatal("import failed")
			}
			id := app.View().Profiles[0].ID
			if result := app.Execute("connect", controllers.Arguments{ProfileID: id}); result.Status != "accepted" {
				t.Fatal("fake session not accepted")
			}
			select {
			case <-runner.started:
			case <-time.After(time.Second):
				t.Fatal("fake session not started")
			}
			requireFailure(t, app.Execute("delete_profile", controllers.Arguments{ProfileID: id}), "busy")
			result := app.Execute("shutdown", controllers.Arguments{})
			if cleanupFailure {
				requireFailure(t, result, "cleanup")
				if app.Execute("get_view", controllers.Arguments{}).Status != "ok" {
					t.Fatal("failed cleanup incorrectly closed the controller")
				}
			} else if result.Status != "ok" || !result.Shutdown || app.View().Snapshot.State != models.Disconnected {
				t.Fatal("shutdown acknowledged before fake cleanup")
			}
		})
	}
}
