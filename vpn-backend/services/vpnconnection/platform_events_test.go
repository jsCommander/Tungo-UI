package vpnconnection

import (
	"context"
	"slices"
	"strings"
	"testing"
	"time"

	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
	"tungo/vpn"
)

type monitoredRunner struct {
	sessionFunc
	events chan PlatformEvent
}

func (r monitoredRunner) WatchPlatformEvents(context.Context) <-chan PlatformEvent { return r.events }

func TestPlatformEventsOnlyReachJournal(t *testing.T) {
	events := make(chan PlatformEvent)
	starts := make(chan string, 2)
	run := func(ctx context.Context, _ vpn.Configuration, update func(models.VPNConnectionSnapshot)) error {
		starts <- "started"
		update(models.VPNConnectionSnapshot{State: models.Connected})
		<-ctx.Done()
		starts <- "stopping"
		return nil
	}
	f := newConnectionFixture(t, t.TempDir(), monitoredRunner{run, events})
	profile, err := f.profiles.Import("Platform", fixtureJSON(t))
	if err != nil {
		t.Fatal(err)
	}
	if err := f.manager.Connect(profile.ID); err != nil {
		t.Fatal(err)
	}
	// No initial event has arrived. Monitoring must not gate startup.
	expectPlatformEvent(t, starts, "started")
	waitState(t, f.manager, models.Connected)
	id := f.manager.Snapshot().SessionID
	for _, event := range []PlatformEvent{NetworkInitiallyUnavailable, NetworkBecameAvailable,
		ActiveNetworkChanged, DeviceGoingToSleep, NetworkBecameUnavailable, DeviceWokeUp,
		NetworkBecameAvailable, NetworkBecameUnavailable, NetworkStatusUnknown} {
		select {
		case events <- event:
		case <-time.After(time.Second):
			t.Fatal("monitor stopped consuming observations")
		}
	}
	// The last unbuffered send confirms the previous loss was recorded.
	if got := f.manager.Snapshot(); got.State != models.Connected || got.SessionID != id || got.Stats.Interruptions != 0 {
		t.Fatalf("observation changed the connection: %+v", got)
	}
	f.manager.Close()
	expectPlatformEvent(t, starts, "stopping")
	waitState(t, f.manager, models.Disconnected)
	entries := sessionEntries(t, f.logs)
	_, _, failure := f.logs.Status()
	var got []string
	for _, entry := range entries {
		if entry.Component != "PLATFORM" {
			continue
		}
		if entry.SessionID == "" || entry.Source != "SERVICE" || entry.ProfileName != "Platform" {
			t.Fatalf("missing platform journal context: %+v", entry)
		}
		message, labeled := strings.CutSuffix(entry.Message, " · platform="+journal.PlatformName())
		if !labeled {
			t.Fatalf("missing platform name: %s", entry.Message)
		}
		label, fields, ok := strings.Cut(message, " · trigger=")
		if !ok || !strings.HasSuffix(fields, " · action=observe_only") || !strings.HasPrefix(entry.Origin, "platform_monitor.") {
			t.Fatalf("missing observation details: %+v", entry)
		}
		if label != "Network status unknown" {
			got = append(got, label)
		}
	}
	want := []string{"Initial network status: unavailable", "Network became available",
		"Active network changed", "Device going to sleep", "Network became unavailable",
		"Device woke up", "Network became available", "Network became unavailable"}
	if failure != "" || !slices.Equal(got, want) {
		t.Fatalf("platform journal: %v, failure: %s", got, failure)
	}
}

func TestTerminalCoreFailureDoesNotStartAnotherRunner(t *testing.T) {
	starts := 0
	f := newConnectionFixture(t, t.TempDir(), sessionFunc(func(ctx context.Context, _ vpn.Configuration, update func(models.VPNConnectionSnapshot)) error {
		starts++
		update(models.VPNConnectionSnapshot{State: models.Connected})
		return models.NewError("connection", "Transport closed")
	}))
	p, err := f.profiles.Import("Transport", fixtureJSON(t))
	if err != nil {
		t.Fatal(err)
	}
	if err := f.manager.Connect(p.ID); err != nil {
		t.Fatal(err)
	}
	waitState(t, f.manager, models.ConnectionError)
	f.manager.Close()
	if starts != 1 || f.manager.Snapshot().Stats.Interruptions != 1 {
		t.Fatalf("runner starts=%d snapshot=%+v", starts, f.manager.Snapshot())
	}
}
