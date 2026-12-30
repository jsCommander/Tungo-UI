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

func TestPlannedSleepKeepsSessionWithoutCountingTransportLoss(t *testing.T) {
	events := make(chan PlatformEvent, 8)
	events <- NetworkInitiallyAvailable
	starts := make(chan string, 4)
	run := func(ctx context.Context, _ vpn.Configuration, update func(models.VPNConnectionSnapshot)) error {
		starts <- "started"
		update(models.VPNConnectionSnapshot{State: models.Connected})
		<-ctx.Done()
		return nil
	}
	f := newConnectionFixture(t, t.TempDir(), monitoredRunner{run, events})
	p, err := f.profiles.Import("Sleep", fixtureJSON(t))
	if err != nil {
		t.Fatal(err)
	}
	if err := f.manager.Connect(p.ID); err != nil {
		t.Fatal(err)
	}
	expectPlatformEvent(t, starts, "started")
	waitState(t, f.manager, models.Connected)
	id := f.manager.Snapshot().SessionID
	events <- DeviceGoingToSleep
	waitState(t, f.manager, models.WaitingForDeviceWakeUp)
	events <- NetworkBecameUnavailable
	events <- NetworkBecameAvailable
	events <- ActiveNetworkChanged
	events <- NetworkBecameUnavailable
	events <- DeviceWokeUp
	waitState(t, f.manager, models.WaitingForNetwork)
	if len(starts) != 0 {
		t.Fatal("network changes during sleep started a tunnel")
	}
	events <- NetworkBecameAvailable
	expectPlatformEvent(t, starts, "started")
	waitState(t, f.manager, models.Connected)
	if got := f.manager.Snapshot(); got.SessionID != id || got.Stats.Interruptions != 0 {
		t.Fatal("planned sleep split the session or counted as a failure")
	}
	events <- DeviceGoingToSleep
	waitState(t, f.manager, models.WaitingForDeviceWakeUp)
	f.manager.Close()
	waitState(t, f.manager, models.Disconnected)
}

func TestWakeDuringCleanupPreservesOriginalStopEvent(t *testing.T) {
	events := make(chan PlatformEvent)
	p := platformEvents{events: events, log: func(string, string) {}}
	ctx, cancel := context.WithTimeout(t.Context(), 3*time.Second)
	defer cancel()
	run := sessionFunc(func(attempt context.Context, _ vpn.Configuration, _ func(models.VPNConnectionSnapshot)) error {
		select {
		case events <- DeviceGoingToSleep:
		case <-ctx.Done():
			return ctx.Err()
		}
		<-attempt.Done()
		select {
		case events <- DeviceWokeUp:
			return nil
		case <-ctx.Done():
			return ctx.Err()
		}
	})
	err, cause := p.run(ctx, 1, run, vpn.Configuration{}, nil)
	if err != nil || cause != DeviceGoingToSleep || p.waitingForWakeUp {
		t.Fatalf("cleanup: cause=%v waiting=%t error=%v", cause, p.waitingForWakeUp, err)
	}
}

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
	var before strings.Builder
	if err := f.logs.ExportPeriod(t.Context(), "run", &before); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(before.String(), "waiting for cleanup · attempt=1 · reason=active_network_changed") ||
		strings.Contains(before.String(), "cleanup confirmed") {
		t.Fatal("journal must show pending cleanup until the runner returns")
	}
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
	var after strings.Builder
	if err := f.logs.ExportPeriod(t.Context(), "run", &after); err != nil {
		t.Fatal(err)
	}
	remaining := after.String()
	for _, step := range []string{"Active network changed", "waiting for cleanup · attempt=1", "cleanup confirmed · attempt=1",
		"VPN connection attempt started · attempt=2", "waiting for cleanup · attempt=2 · reason=network_unavailable", "cleanup confirmed · attempt=2"} {
		var found bool
		_, remaining, found = strings.Cut(remaining, step)
		if !found {
			t.Fatalf("missing or out-of-order cleanup step: %s", step)
		}
	}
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
		text, source, found := strings.Cut(message, " · source=platform_monitor.")
		if !found || (strings.HasPrefix(text, "Device ") && source != "power") ||
			(!strings.HasPrefix(text, "Device ") && source != "network") {
			t.Fatalf("missing or incorrect platform monitor source: %s", message)
		}
		got = append(got, text)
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
	var export strings.Builder
	if err := f.logs.ExportPeriod(t.Context(), "run", &export); err != nil {
		t.Fatal(err)
	}
	remaining := export.String()
	for _, message := range []string{
		"VPN connection attempt started · attempt=1",
		"retry scheduled · attempt=1 · delay_ms=500 · reason=connection",
		"VPN connection attempt started · attempt=2",
	} {
		var found bool
		_, remaining, found = strings.Cut(remaining, message)
		if !found {
			t.Fatalf("journal export missing or out of order: %s", message)
		}
	}
}
