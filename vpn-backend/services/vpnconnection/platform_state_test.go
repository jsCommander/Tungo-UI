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

func TestPlatformFollowsRoutingReplacementWithoutReleasingForeground(t *testing.T) {
	events := make(chan string, 32)
	platform := statePlatformSession{events: events, run: func(ctx context.Context, _ clientconfig.Configuration, update func(models.VPNConnectionSnapshot)) error {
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
	routing := service.RoutingView().Settings
	routing.RUPreset = false
	if err := service.SaveRouting(routing, false); err != nil {
		t.Fatal(err)
	}
	for _, event := range []string{"disconnecting", "disconnected", "connecting", "active", "connected"} {
		expectPlatformEvent(t, events, event)
	}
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
