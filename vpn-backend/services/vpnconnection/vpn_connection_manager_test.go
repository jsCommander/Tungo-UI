package vpnconnection

import (
	"context"
	"slices"
	"testing"
	"time"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/internal/testprofile"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
	"tungo-app/vpn-backend/services/profiles"
	"tungo-app/vpn-backend/services/routing"
	"tungo/vpn"
)

func sessionEntries(t *testing.T, logs *journal.Journal) []models.JournalEntry {
	t.Helper()
	page, err := logs.Query(models.JournalQuery{Limit: 500})
	if err != nil {
		t.Fatal(err)
	}
	slices.Reverse(page.Entries)
	return page.Entries
}

func fixtureJSON(t *testing.T) []byte {
	t.Helper()
	return testprofile.JSON(t)
}

type sessionFunc func(context.Context, vpn.Configuration, func(models.VPNConnectionSnapshot)) error

func (f sessionFunc) Run(ctx context.Context, c vpn.Configuration, update func(models.VPNConnectionSnapshot)) error {
	return f(ctx, c, update)
}

type connectionFixture struct {
	manager  *VPNConnectionManager
	profiles *profiles.Profiles
	logs     *journal.Journal
	db       *database.Database
}

func newConnectionFixture(t *testing.T, dir string, runner TunnelRunner) connectionFixture {
	t.Helper()
	db, err := database.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	if err := profiles.MigrateJSON(db); err != nil {
		t.Fatal(err)
	}
	// A failed routing migration is exposed by Rules without hiding profiles.
	_ = routing.MigrateJSON(db)
	p, err := profiles.New(db)
	if err != nil {
		t.Fatal(err)
	}
	logs, err := journal.New(db, ServiceVersion)
	if err != nil {
		t.Fatal(err)
	}
	logs.Append(journal.NewEntry("info", "TunGo готов к работе"))
	manager := NewManager(p, routing.New(db), logs, db, runner, func() {}, false)
	t.Cleanup(manager.Close)
	return connectionFixture{manager, p, logs, db}
}

func waitState(t *testing.T, s *VPNConnectionManager, state models.VPNConnectionState) {
	t.Helper()
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if s.Snapshot().State == state {
			return
		}
		time.Sleep(time.Millisecond)
	}
	t.Fatalf("connection never reached %s", state)
}

func TestReportAfterProfileDeletionAndRestart(t *testing.T) {
	dir := t.TempDir()
	const detail = "Work VPN: lookup EXAMPLE.invalid on 192.0.2.1:53; read tcp 192.0.2.2:5012->203.0.113.12:443: EOF"
	f := newConnectionFixture(t, dir, sessionFunc(func(ctx context.Context, _ vpn.Configuration, _ func(models.VPNConnectionSnapshot)) error {
		entry := journal.NewEntry("warn", detail)
		entry.Source, entry.Component = "CORE", "TRANSPORT"
		journal.ForwardSessionLog(ctx, entry)
		return models.NewError("connection", "VPN session failed")
	}))
	p, err := f.profiles.Import("Work VPN", fixtureJSON(t))
	if err != nil {
		t.Fatal(err)
	}
	if err := f.manager.Connect(p.ID); err != nil {
		t.Fatal(err)
	}
	waitState(t, f.manager, models.ConnectionError)
	f.manager.Close()
	if _, err := f.profiles.Delete(p.ID); err != nil {
		t.Fatal(err)
	}
	if err := f.db.Close(); err != nil {
		t.Fatal(err)
	}
	db, err := database.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	page, err := db.QueryJournal(models.JournalQuery{Component: "TRANSPORT"})
	if err != nil || len(page.Entries) != 1 || page.Entries[0].Message != detail {
		t.Fatalf("local diagnostic lost: %v, %v", page, err)
	}
	want := "[profile]: lookup [vpn-server] on 192.0.2.1:53; read tcp 192.0.2.2:5012->[vpn-server]:443: EOF"
	if got := journal.ReportMessage(page.Entries[0]); got != want {
		t.Fatalf("report: %q, want %q", got, want)
	}
}

func TestSessionCancellationWaitsForCleanupAndRecordsHistory(t *testing.T) {
	started, cleanup := make(chan struct{}), make(chan struct{})
	runner := sessionFunc(func(ctx context.Context, _ vpn.Configuration, update func(models.VPNConnectionSnapshot)) error {
		update(models.VPNConnectionSnapshot{State: models.Connected, Stats: models.VPNConnectionStats{RXBytes: 42}})
		close(started)
		<-ctx.Done()
		<-cleanup
		return nil
	})
	f := newConnectionFixture(t, t.TempDir(), runner)
	t.Cleanup(func() {
		select {
		case <-cleanup:
		default:
			close(cleanup)
		}
	})
	p, err := f.profiles.Import("Fixture", fixtureJSON(t))
	if err != nil {
		t.Fatal(err)
	}
	if err := f.manager.Connect(p.ID); err != nil {
		t.Fatal(err)
	}
	select {
	case <-started:
	case <-time.After(time.Second):
		t.Fatal("not started")
	}
	if f.manager.Connect(p.ID) == nil || f.manager.Snapshot().ProfileID != p.ID {
		t.Fatal("duplicate/active profile protection missing")
	}
	f.manager.Disconnect()
	f.manager.Disconnect()
	if f.manager.Snapshot().State != models.Disconnecting {
		t.Fatal("cleanup not pending")
	}
	closed := make(chan struct{})
	go func() { f.manager.Close(); close(closed) }()
	select {
	case <-closed:
		t.Fatal("skipped cleanup")
	case <-time.After(20 * time.Millisecond):
	}
	close(cleanup)
	select {
	case <-closed:
	case <-time.After(time.Second):
		t.Fatal("cleanup stuck")
	}
	if got := f.manager.Snapshot(); got.State != models.Disconnected || got.ProfileID != "" {
		t.Fatal("incorrect final state")
	}
	history, err := f.db.Sessions(10)
	if err != nil || len(history) != 1 || history[0].Stats.RXBytes != 42 || history[0].EndedAt == "" || history[0].State != models.Disconnected {
		t.Fatal("history did not confirm cleanup", err)
	}
	entries := sessionEntries(t, f.logs)
	_, _, failure := f.logs.Status()
	if failure != "" || len(entries) != 10 || entries[3].Message != "VPN connection attempt started · attempt=1 · state=connecting · platform="+journal.PlatformName() {
		t.Fatal("unexpected session journal entries", entries)
	}
	for _, entry := range entries[1:] {
		if entry.SessionID != history[0].ID || entry.ProfileName != p.Name {
			t.Fatal("journal lost profile/session context")
		}
	}
	status, err := f.logs.Query(models.JournalQuery{Component: "STATUS", Level: "debug"})
	if err != nil || len(status.Entries) != 4 || status.Entries[0].Message != "VPN state: disconnecting → disconnected · platform="+journal.PlatformName() {
		t.Fatal("VPN transitions were not recorded", status, err)
	}
	stats, err := f.logs.Query(models.JournalQuery{Component: "STATS", Level: "debug"})
	if err != nil || len(stats.Entries) != 0 {
		t.Fatal("VPN counters leaked into the journal", stats, err)
	}
}

func TestSessionCountsInterruptionsOncePerOutage(t *testing.T) {
	states := make(chan models.VPNConnectionState)
	updated := make(chan struct{})
	runner := sessionFunc(func(ctx context.Context, _ vpn.Configuration, update func(models.VPNConnectionSnapshot)) error {
		for {
			select {
			case <-ctx.Done():
				return nil
			case state := <-states:
				update(models.VPNConnectionSnapshot{State: state})
				select {
				case updated <- struct{}{}:
				case <-ctx.Done():
					return nil
				}
			}
		}
	})
	f := newConnectionFixture(t, t.TempDir(), runner)
	profile, err := f.profiles.Import("Fixture", fixtureJSON(t))
	if err != nil || f.manager.Connect(profile.ID) != nil {
		t.Fatal("cannot start", err)
	}
	for _, step := range []struct {
		state models.VPNConnectionState
		count uint64
	}{
		{models.Connecting, 0},
		{models.Connected, 0},
		{models.Reconnecting, 1},
		{models.Reconnecting, 1},
		{models.Connected, 1},
		{models.Reconnecting, 2},
		{models.Connected, 2},
	} {
		select {
		case states <- step.state:
		case <-time.After(time.Second):
			t.Fatal("session did not receive the next state")
		}
		select {
		case <-updated:
		case <-time.After(time.Second):
			t.Fatal("session did not publish the next state")
		}
		if got := f.manager.Snapshot().Stats.Interruptions; got != step.count {
			t.Fatalf("%s: interruptions = %d, want %d", step.state, got, step.count)
		}
	}
	f.manager.Close()
	history, err := f.manager.History(1)
	if err != nil || len(history) != 1 || history[0].Stats.Interruptions != 2 {
		t.Fatalf("clean shutdown should preserve two interruptions: %+v, %v", history, err)
	}
	if err := f.manager.Connect(profile.ID); err != nil || f.manager.Snapshot().Stats.Interruptions != 0 {
		t.Fatal("new session did not reset the counter", err)
	}
}

func TestCleanupFailureBlocksReplacementAndIsRecorded(t *testing.T) {
	runner := sessionFunc(func(ctx context.Context, _ vpn.Configuration, update func(models.VPNConnectionSnapshot)) error {
		update(models.VPNConnectionSnapshot{State: models.Connected})
		<-ctx.Done()
		return models.NewError("cleanup", "Не удалось восстановить DNS")
	})
	f := newConnectionFixture(t, t.TempDir(), runner)
	p, err := f.profiles.Import("Fixture", fixtureJSON(t))
	if err != nil || f.manager.Connect(p.ID) != nil {
		t.Fatal("cannot start", err)
	}
	waitState(t, f.manager, models.Connected)
	f.manager.Close()
	snapshot := f.manager.Snapshot()
	if snapshot.State != models.ConnectionError || snapshot.Error == nil || snapshot.Error.Code != "cleanup" {
		t.Fatal("cleanup failure hidden")
	}
	if f.manager.Connect(p.ID) == nil {
		t.Fatal("second tunnel allowed after failed cleanup")
	}
	history, err := f.db.Sessions(10)
	if err != nil || len(history) != 1 || history[0].Error == nil || history[0].Error.Code != "cleanup" {
		t.Fatal("failed cleanup lost from history")
	}
}

func TestStorageFailureCannotPreventNetworkShutdown(t *testing.T) {
	runner := sessionFunc(func(ctx context.Context, _ vpn.Configuration, update func(models.VPNConnectionSnapshot)) error {
		update(models.VPNConnectionSnapshot{State: models.Connected})
		<-ctx.Done()
		return nil
	})
	f := newConnectionFixture(t, t.TempDir(), runner)
	p, err := f.profiles.Import("Fixture", fixtureJSON(t))
	if err != nil || f.manager.Connect(p.ID) != nil {
		t.Fatal("cannot start", err)
	}
	waitState(t, f.manager, models.Connected)
	f.db.Close()
	f.manager.Close()
	if f.manager.Snapshot().State != models.Disconnected {
		t.Fatal("database failure prevented cleanup")
	}
	_, _, failure := f.logs.Status()
	if failure == "" {
		t.Fatal("lost persistence was hidden")
	}
}
