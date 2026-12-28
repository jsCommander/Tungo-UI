package vpnconnection

import (
	"context"
	"errors"
	"testing"
	"time"

	"tungo-app/vpn-backend/models"
	clientconfig "tungo/vpn"
)

type statePlatformSession struct {
	run    sessionFunc
	events chan string
}

func (s statePlatformSession) Run(ctx context.Context, cfg clientconfig.Configuration, update func(models.VPNConnectionSnapshot)) error {
	return s.run(ctx, cfg, update)
}
func (s statePlatformSession) SetState(state string)    { s.events <- state }
func (s statePlatformSession) SupportsAppRouting() bool { return true }
func (s statePlatformSession) SetActive(active bool) {
	if active {
		s.events <- "active"
	} else {
		s.events <- "inactive"
	}
}

func expectPlatformEvent(t *testing.T, events <-chan string, expected string) {
	t.Helper()
	select {
	case actual := <-events:
		if actual != expected {
			t.Fatalf("platform event = %q, want %q", actual, expected)
		}
	case <-time.After(time.Second):
		t.Fatalf("platform never received %q", expected)
	}
}

func TestAndroidTimeoutRestartsTunnelWithinSession(t *testing.T) {
	events := make(chan string, 16)
	attempt := 0
	platform := statePlatformSession{events: events, run: func(ctx context.Context, _ clientconfig.Configuration, update func(models.VPNConnectionSnapshot)) error {
		attempt++
		update(models.VPNConnectionSnapshot{State: models.Connecting})
		switch attempt {
		case 1:
			update(models.VPNConnectionSnapshot{State: models.Connected})
			update(models.VPNConnectionSnapshot{State: models.Reconnecting, Stats: models.VPNConnectionStats{RXBytes: 42}})
		case 2:
			// Still offline for the entire replacement attempt.
		default:
			update(models.VPNConnectionSnapshot{State: models.Connected, Stats: models.VPNConnectionStats{RXBytes: 5}})
			<-ctx.Done()
			return nil
		}
		return models.NewError("connection_timeout", "Readiness timed out")
	}}
	f := newConnectionFixture(t, t.TempDir(), platform)
	f.manager.EnableRecovery()
	p, err := f.profiles.Import("Recovery", fixtureJSON(t))
	if err != nil {
		t.Fatal(err)
	}
	if err := f.manager.Connect(p.ID); err != nil {
		t.Fatal(err)
	}
	for _, event := range []string{"connecting", "active", "connected", "reconnecting", "restarting", "connected"} {
		expectPlatformEvent(t, events, event)
	}
	f.manager.Close()
	expectPlatformEvent(t, events, "disconnecting")
	expectPlatformEvent(t, events, "disconnected")
	expectPlatformEvent(t, events, "inactive")
	history, err := f.manager.History(10)
	if err != nil || len(history) != 1 || history[0].Stats.RXBytes != 47 || history[0].Stats.Interruptions != 1 || attempt != 3 {
		t.Fatalf("attempts=%d history=%+v err=%v", attempt, history, err)
	}
}

func TestAndroidRecoveryStops(t *testing.T) {
	for _, scenario := range []string{"initial timeout", "disconnect during cleanup", "cleanup", "permission"} {
		t.Run(scenario, func(t *testing.T) {
			attempts := 0
			runner := sessionFunc(func(ctx context.Context, _ clientconfig.Configuration, update func(models.VPNConnectionSnapshot)) error {
				attempts++
				if attempts > 1 {
					return errors.New("unexpected retry")
				}
				if scenario != "initial timeout" {
					update(models.VPNConnectionSnapshot{State: models.Connected})
					update(models.VPNConnectionSnapshot{State: models.Reconnecting})
				}
				switch scenario {
				case "disconnect during cleanup":
					<-ctx.Done()
				case "cleanup", "permission":
					return models.NewError(scenario, "Terminal failure")
				}
				return models.NewError("connection_timeout", "Readiness timed out")
			})
			f := newConnectionFixture(t, t.TempDir(), runner)
			f.manager.EnableRecovery()
			p, err := f.profiles.Import("Recovery", fixtureJSON(t))
			if err != nil {
				t.Fatal(err)
			}
			if err := f.manager.Connect(p.ID); err != nil {
				t.Fatal(err)
			}
			if scenario == "disconnect during cleanup" {
				waitState(t, f.manager, models.Reconnecting)
				f.manager.Close()
				waitState(t, f.manager, models.Disconnected)
			} else {
				waitState(t, f.manager, models.ConnectionError)
			}
			if attempts != 1 || f.manager.requestedProfile != "" {
				t.Fatalf("attempts=%d, request not cleared or unexpected retry", attempts)
			}
		})
	}
}

func TestPlatformReceivesConfirmedStatesAndWaitsForCleanup(t *testing.T) {
	for _, failure := range []error{nil, errors.New("fixture failure")} {
		t.Run(map[bool]string{true: "success", false: "failure"}[failure == nil], func(t *testing.T) {
			events := make(chan string, 32)
			cleanup := make(chan struct{})
			stopped := make(chan struct{})
			platform := statePlatformSession{events: events, run: func(ctx context.Context, _ clientconfig.Configuration, update func(models.VPNConnectionSnapshot)) error {
				update(models.VPNConnectionSnapshot{State: "connected"})
				update(models.VPNConnectionSnapshot{State: "connected", Stats: models.VPNConnectionStats{RXBytes: 42}})
				update(models.VPNConnectionSnapshot{State: "reconnecting"})
				update(models.VPNConnectionSnapshot{State: "connected"})
				<-ctx.Done()
				// A stale network event after cancellation cannot restore the
				// connected notification while cleanup is still pending.
				update(models.VPNConnectionSnapshot{State: "connected"})
				close(stopped)
				<-cleanup
				return failure
			}}
			fixture := newConnectionFixture(t, t.TempDir(), platform)
			service := fixture.manager
			t.Cleanup(func() { close(cleanup) })
			profile, err := fixture.profiles.Import("Platform fixture", fixtureJSON(t))
			if err != nil {
				t.Fatal(err)
			}
			if err := service.Connect(profile.ID); err != nil {
				t.Fatal(err)
			}
			for _, event := range []string{"connecting", "active", "connected", "reconnecting", "connected"} {
				expectPlatformEvent(t, events, event)
			}
			service.Disconnect()
			service.Disconnect()
			expectPlatformEvent(t, events, "disconnecting")
			select {
			case <-stopped:
			case <-time.After(time.Second):
				t.Fatal("cancellation did not reach the network session")
			}
			select {
			case event := <-events:
				t.Fatalf("platform changed before cleanup: %q", event)
			default:
			}
			cleanup <- struct{}{}
			service.Close()
			final := "disconnected"
			if failure != nil {
				final = "error"
			}
			expectPlatformEvent(t, events, final)
			expectPlatformEvent(t, events, "inactive")
			select {
			case event := <-events:
				t.Fatalf("duplicate platform transition: %q", event)
			default:
			}
		})
	}
}

func TestPlatformReportsTunnelRestartUntilTheReplacementIsReady(t *testing.T) {
	events := make(chan string, 32)
	starts := make(chan string, 2)
	ready := make(chan struct{}, 1)
	ready <- struct{}{}
	platform := statePlatformSession{events: events, run: func(ctx context.Context, _ clientconfig.Configuration, update func(models.VPNConnectionSnapshot)) error {
		update(models.VPNConnectionSnapshot{State: models.Connecting})
		starts <- "started"
		select {
		case <-ctx.Done():
			return nil
		case <-ready:
		}
		update(models.VPNConnectionSnapshot{State: "connected"})
		<-ctx.Done()
		return nil
	}}
	fixture := newConnectionFixture(t, t.TempDir(), platform)
	service := fixture.manager
	profile, err := fixture.profiles.Import("Routing platform fixture", fixtureJSON(t))
	if err != nil {
		t.Fatal(err)
	}
	if err := service.Connect(profile.ID); err != nil {
		t.Fatal(err)
	}
	for _, event := range []string{"connecting", "active", "connected"} {
		expectPlatformEvent(t, events, event)
	}
	expectPlatformEvent(t, starts, "started")
	first := service.Snapshot()
	if err := service.Reconnect(); err != nil {
		t.Fatal(err)
	}
	for _, event := range []string{"restarting", "active"} {
		expectPlatformEvent(t, events, event)
	}
	expectPlatformEvent(t, starts, "started")
	if next := service.Snapshot(); next.State != models.Restarting || next.SessionID == first.SessionID || next.ProfileID != profile.ID {
		t.Fatal("the replacement did not retain the restart status with a new session and the same profile")
	}
	ready <- struct{}{}
	expectPlatformEvent(t, events, "connected")
	service.Close()
	for _, event := range []string{"disconnecting", "disconnected", "inactive"} {
		expectPlatformEvent(t, events, event)
	}
}

func TestPlatformDoesNotReportConnectedWhenNetworkStartFails(t *testing.T) {
	events := make(chan string, 8)
	platform := statePlatformSession{events: events, run: func(context.Context, clientconfig.Configuration, func(models.VPNConnectionSnapshot)) error {
		return errors.New("fixture connection failed")
	}}
	fixture := newConnectionFixture(t, t.TempDir(), platform)
	service := fixture.manager
	profile, err := fixture.profiles.Import("Failed platform fixture", fixtureJSON(t))
	if err != nil {
		t.Fatal(err)
	}
	if err := service.Connect(profile.ID); err != nil {
		t.Fatal(err)
	}
	for _, event := range []string{"connecting", "active", "error", "inactive"} {
		expectPlatformEvent(t, events, event)
	}
	service.Close()
	if service.Snapshot().State != "error" {
		t.Fatal("platform failure differs from the authoritative backend snapshot")
	}
}
