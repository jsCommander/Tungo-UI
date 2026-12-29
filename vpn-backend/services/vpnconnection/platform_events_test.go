package vpnconnection

import (
	"context"
	"slices"
	"testing"
	"time"

	"tungo-app/vpn-backend/models"
	"tungo/vpn"
)

type monitoredRunner struct {
	sessionFunc
	events chan PlatformEvent
}

func (r monitoredRunner) WatchPlatformEvents(context.Context) <-chan PlatformEvent { return r.events }

func TestPlatformChangesWaitForCleanupAndRespectDisconnect(t *testing.T) {
	events := make(chan PlatformEvent, 8)
	events <- NetworkInitiallyUnavailable
	starts := make(chan string, 8)
	cleanup, release := context.WithCancel(t.Context())
	defer release()
	run := func(ctx context.Context, _ vpn.Configuration, update func(models.VPNConnectionSnapshot)) error {
		starts <- "started"
		update(models.VPNConnectionSnapshot{State: models.Connected})
		<-ctx.Done()
		starts <- "stopping"
		<-cleanup.Done()
		starts <- "cleaned"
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
	idle := func() {
		t.Helper()
		select {
		case event := <-starts:
			t.Fatalf("unexpected tunnel event %q", event)
		case <-time.After(30 * time.Millisecond):
		}
	}
	waitState(t, f.manager, models.WaitingForNetwork)
	idle()
	events <- NetworkBecameAvailable
	expectPlatformEvent(t, starts, "started")
	events <- ActiveNetworkChanged
	expectPlatformEvent(t, starts, "stopping")
	events <- DeviceGoingToSleep
	events <- DeviceGoingToSleep
	idle()
	release()
	expectPlatformEvent(t, starts, "cleaned")
	waitState(t, f.manager, models.WaitingForDeviceWakeUp)
	events <- NetworkBecameUnavailable
	events <- DeviceWokeUp
	events <- DeviceWokeUp
	waitState(t, f.manager, models.WaitingForNetwork)
	idle()
	events <- NetworkBecameAvailable
	expectPlatformEvent(t, starts, "started")
	events <- NetworkBecameUnavailable
	expectPlatformEvent(t, starts, "stopping")
	expectPlatformEvent(t, starts, "cleaned")
	waitState(t, f.manager, models.WaitingForNetwork)
	f.manager.Close()
	events <- NetworkBecameAvailable
	idle()
	waitState(t, f.manager, models.Disconnected)
	entries, _, failure := f.logs.Snapshot()
	var got []string
	for _, entry := range entries {
		if entry.Component != "PLATFORM" {
			continue
		}
		if entry.SessionID == "" || entry.Source != "SERVICE" || entry.ProfileName != "Platform" {
			t.Fatalf("missing platform journal context: %+v", entry)
		}
		got = append(got, entry.Message)
	}
	want := []string{"Initial network status: unavailable", "Network became available",
		"Active network changed", "Device going to sleep", "Network became unavailable",
		"Device woke up", "Network became available", "Network became unavailable"}
	if failure != "" || !slices.Equal(got, want) {
		t.Fatalf("platform journal: %v, failure: %s", got, failure)
	}
}

func TestBackendRetriesLostTransportWithoutPlatformChange(t *testing.T) {
	starts := make(chan string, 2)
	first := true
	f := newConnectionFixture(t, t.TempDir(), sessionFunc(func(ctx context.Context, _ vpn.Configuration, update func(models.VPNConnectionSnapshot)) error {
		update(models.VPNConnectionSnapshot{State: models.Connected})
		if first {
			first = false
			return models.NewError("connection", "Transport closed")
		}
		starts <- "restored"
		<-ctx.Done()
		return nil
	}))
	p, err := f.profiles.Import("Transport", fixtureJSON(t))
	if err != nil {
		t.Fatal(err)
	}
	if err := f.manager.Connect(p.ID); err != nil {
		t.Fatal(err)
	}
	expectPlatformEvent(t, starts, "restored")
	f.manager.Close()
}
