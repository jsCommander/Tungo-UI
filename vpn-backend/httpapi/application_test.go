package httpapi_test

import (
	"context"
	"encoding/json"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/httpapi"
	"tungo-app/vpn-backend/internal/testprofile"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/vpnconnection"
	"tungo/vpn"
)

func newApplication(t *testing.T, runner vpnconnection.TunnelRunner, test bool) *httpapi.Application {
	t.Helper()
	db, err := database.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	app, err := httpapi.NewApplication(db, runner, test)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(app.Close)
	return app
}

func appView(t *testing.T, app *httpapi.Application) models.AppView {
	t.Helper()
	view, err := app.View()
	if err != nil {
		t.Fatal(err)
	}
	return view
}

func fixture(t *testing.T) string {
	t.Helper()
	return string(testprofile.JSON(t))
}

func requireFailure(t *testing.T, result httpapi.Result, code string) {
	t.Helper()
	safe, ok := result.Value.(*models.AppError)
	if result.Status != "failed" || !ok || safe.Code != code || result.Shutdown {
		t.Fatalf("expected safe %s error, got %#v", code, result)
	}
}

func TestInvalidSQLiteProfileDoesNotBlockStartupOrRepair(t *testing.T) {
	db, err := database.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	if err := db.InsertProfile(models.VPNProfile{
		Summary:  models.VPNProfileSummary{ID: "existing", Name: "Existing"},
		Identity: []byte("legacy"), Configuration: []byte("unreadable-private-data"),
	}); err != nil {
		t.Fatal(err)
	}
	app, err := httpapi.NewApplication(db, nil, false)
	if err != nil {
		t.Fatal(err)
	}
	defer app.Close()
	raw, err := json.Marshal(appView(t, app))
	if err != nil || !strings.Contains(string(raw), `"invalid":true`) || strings.Contains(string(raw), "unreadable-private-data") {
		t.Fatal("invalid profile not safely represented", err)
	}
	requireFailure(t, app.Execute("connect", httpapi.Arguments{ProfileID: "existing"}), "invalid_profile")
	result := app.Execute("update_profile", httpapi.Arguments{ProfileID: "existing", Name: "Existing", Content: fixture(t)})
	profiles := appView(t, app).Profiles
	if result.Status != "ok" || len(profiles) != 1 || profiles[0].ID != "existing" || profiles[0].Invalid {
		t.Fatal("profile replacement did not clear invalid flag")
	}
}

func TestCommandsComposeServicesWithoutTransport(t *testing.T) {
	app := newApplication(t, nil, true)
	imported := app.Execute("import_profile", httpapi.Arguments{Name: "Fixture", Content: fixture(t)})
	if imported.Status != "ok" {
		t.Fatal("profile import rejected", imported.Value)
	}
	view := appView(t, app)
	if len(view.Profiles) != 1 || view.Settings.ThemeMode != "system" || view.Snapshot.State != models.Disconnected {
		t.Fatal("service state not composed")
	}
	id := view.Profiles[0].ID
	requireFailure(t, app.Execute("connect", httpapi.Arguments{ProfileID: id}), "test_profile")
	requireFailure(t, app.Execute("apply_routing", httpapi.Arguments{}), "test_profile")
	events := httpapi.Arguments{Events: []models.ClientEvent{{ID: "event-1", Code: "app_opened"}}}
	for range 2 {
		if result := app.Execute("record_events", events); result.Status != "ok" {
			t.Fatal("event rejected", result.Value)
		}
	}
	result := app.Execute("query_journal", httpapi.Arguments{Query: models.JournalQuery{Source: "UI"}})
	page, ok := result.Value.(models.JournalPage)
	if result.Status != "ok" || !ok || len(page.Entries) != 1 || page.Entries[0].ClientID != "event-1" {
		t.Fatal("safe event deduplication changed")
	}
	requireFailure(t, app.Execute("record_events", httpapi.Arguments{Events: make([]models.ClientEvent, 33)}), "journal_event")
	requireFailure(t, app.Execute("record_events", httpapi.Arguments{Events: []models.ClientEvent{{ID: "unsafe", Code: "private-payload"}}}), "journal_event")
	requireFailure(t, app.Execute("set_settings", httpapi.Arguments{}), "settings_invalid")
	requireFailure(t, app.Execute("set_routing", httpapi.Arguments{}), "routing_invalid")
	requireFailure(t, app.Execute("unknown-private-command", httpapi.Arguments{}), "command")

	next := view.Settings
	next.ThemeMode = "dark"
	next.SelectedProfileID = id
	result = app.Execute("set_settings", httpapi.Arguments{Settings: &next})
	if result.Status != "ok" || appView(t, app).Settings.ThemeMode != "dark" {
		t.Fatal("saved preferences missing from view")
	}
	requireFailure(t, app.Execute("set_settings", httpapi.Arguments{Settings: &next}), "settings_conflict")
	result = app.Execute("get_sessions", httpapi.Arguments{})
	history, ok := result.Value.([]models.VPNSessionView)
	if result.Status != "ok" || !ok || len(history) != 0 {
		t.Fatal("test commands started a network session")
	}
	result = app.Execute("get_view", httpapi.Arguments{})
	if _, ok := result.Value.(models.AppView); result.Status != "ok" || !ok {
		t.Fatal("controller returned a transport-specific view")
	}
	raw, err := json.Marshal(result.Value)
	if err != nil || strings.Contains(string(raw), "MLKEM") || strings.Contains(string(raw), "PresharedKey") {
		t.Fatal("configuration escaped into application view", err)
	}
	select {
	case <-app.Changes():
	default:
		t.Fatal("adapter cannot observe service changes")
	}
	if app.Execute("delete_profile", httpapi.Arguments{ProfileID: id}).Status != "ok" || len(appView(t, app).Profiles) != 0 {
		t.Fatal("profile deletion failed")
	}
	if app.Execute("clear_journal", httpapi.Arguments{}).Status != "ok" ||
		len(app.Execute("query_journal", httpapi.Arguments{}).Value.(models.JournalPage).Entries) != 0 {
		t.Fatal("journal clear failed")
	}
	app.Close()
	requireFailure(t, app.Execute("get_view", httpapi.Arguments{}), "closing")
}

func TestConcurrentSettingsWritesRespectRevision(t *testing.T) {
	app := newApplication(t, nil, true)
	next := appView(t, app).Settings
	next.ThemeMode = "dark"
	var saved atomic.Int32
	var wg sync.WaitGroup
	for range 12 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			result := app.Execute("set_settings", httpapi.Arguments{Settings: &next})
			if result.Status == "ok" {
				saved.Add(1)
			} else {
				requireFailure(t, result, "settings_conflict")
			}
			if _, err := app.View(); err != nil {
				t.Error(err)
			}
		}()
	}
	wg.Wait()
	if saved.Load() != 1 || appView(t, app).Settings.Revision != 1 {
		t.Fatal("concurrent stale settings changed confirmed revision")
	}
}

func TestFailedEventBatchNotifiesAboutAlreadyCommittedEvents(t *testing.T) {
	app := newApplication(t, nil, true)
	requireFailure(t, app.Execute("record_events", httpapi.Arguments{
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
	page := app.Execute("query_journal", httpapi.Arguments{Query: models.JournalQuery{Source: "UI"}})
	entries, ok := page.Value.(models.JournalPage)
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
			if app.Execute("import_profile", httpapi.Arguments{Name: "Fixture", Content: fixture(t)}).Status != "ok" {
				t.Fatal("import failed")
			}
			id := appView(t, app).Profiles[0].ID
			if result := app.Execute("connect", httpapi.Arguments{ProfileID: id}); result.Status != "accepted" {
				t.Fatal("fake session not accepted")
			}
			select {
			case <-runner.started:
			case <-time.After(time.Second):
				t.Fatal("fake session not started")
			}
			requireFailure(t, app.Execute("delete_profile", httpapi.Arguments{ProfileID: id}), "busy")
			result := app.Execute("shutdown", httpapi.Arguments{})
			if cleanupFailure {
				requireFailure(t, result, "cleanup")
				if app.Execute("get_view", httpapi.Arguments{}).Status != "ok" {
					t.Fatal("failed cleanup incorrectly closed the controller")
				}
			} else if result.Status != "ok" || !result.Shutdown || appView(t, app).Snapshot.State != models.Disconnected {
				t.Fatal("shutdown acknowledged before fake cleanup")
			}
		})
	}
}
