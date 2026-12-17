package vpnconnection

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/routing"
	"tungo/vpn"
)

type routingSession struct{ run sessionFunc }

func (routingSession) SupportsAppRouting() bool { return true }
func (r routingSession) Run(ctx context.Context, c vpn.Configuration, update func(models.VPNConnectionSnapshot)) error {
	return r.run(ctx, c, update)
}

type routingPlatformSession struct {
	routingSession
	active chan bool
}

func (r routingPlatformSession) SetActive(active bool) { r.active <- active }

func TestRoutingChoicesPersistAndRejectStaleOrInvalidEdits(t *testing.T) {
	dir := t.TempDir()
	f := newConnectionFixture(t, dir, routingSession{})
	initial := f.manager.RoutingView()
	if !initial.Supported || !initial.Settings.RUPreset || len(initial.Preset) != 112 {
		t.Fatal("missing default preset")
	}
	defaultExcluded := routing.ExcludedPackages(initial.Settings, initial.Preset)
	if !slices.Contains(defaultExcluded, "ru.oneme.app") || !slices.Contains(defaultExcluded, "ru.sbcs.store") ||
		!slices.Contains(defaultExcluded, "ru.rshb.dbo") || slices.Contains(defaultExcluded, "ru.utk.dostavka") {
		t.Fatal("expanded preset does not select the expected Android packages")
	}
	r := initial.Settings
	r.BypassPackages = []string{"com.example.personal", "com.example.personal"}
	r.VPNPackages = []string{"ru.sberbankmobile"}
	if err := f.manager.SaveRouting(r, false); err != nil {
		t.Fatal(err)
	}
	if f.manager.SaveRouting(r, false) == nil {
		t.Fatal("stale edit accepted")
	}
	r = f.manager.RoutingView().Settings
	excluded := routing.ExcludedPackages(r, routing.Preset())
	if slices.Contains(excluded, "ru.sberbankmobile") || !slices.Contains(excluded, "com.example.personal") || !slices.Contains(excluded, "ru.rostel") || len(r.BypassPackages) != 1 {
		t.Fatal("override/preset normalization lost")
	}
	r.RUPreset = false
	if err := f.manager.SaveRouting(r, false); err != nil {
		t.Fatal(err)
	}
	expected := f.manager.RoutingView().Settings
	for _, id := range []string{"ru.*", "com.example\nsecret-marker", "", "https://example.invalid/private"} {
		next := routing.Clone(expected)
		next.BypassPackages = []string{id}
		err := f.manager.SaveRouting(next, false)
		if err == nil || strings.Contains(err.Error(), "secret-marker") || strings.Contains(err.Error(), "example.invalid") {
			t.Fatal("unsafe validation", err)
		}
		if !reflect.DeepEqual(expected, f.manager.RoutingView().Settings) {
			t.Fatal("invalid edit changed settings")
		}
	}
	restored := newConnectionFixture(t, dir, routingSession{}).manager.RoutingView().Settings
	if !reflect.DeepEqual(expected, restored) {
		t.Fatal("routing did not survive restart")
	}
	entries, _, _ := f.logs.Snapshot()
	logs, _ := json.Marshal(entries)
	if strings.Contains(string(logs), "com.example.personal") || strings.Contains(string(logs), "ru.sberbankmobile") {
		t.Fatal("application choices leaked")
	}
}

func TestRoutingReplacementWaitsForCleanupAndUsesLatestSelection(t *testing.T) {
	started := make(chan models.AppRoutingSettings, 3)
	cleanup := make(chan struct{})
	var once sync.Once
	runner := routingSession{run: func(ctx context.Context, _ vpn.Configuration, update func(models.VPNConnectionSnapshot)) error {
		update(models.VPNConnectionSnapshot{State: models.Connected})
		started <- SessionRouting(ctx)
		<-ctx.Done()
		<-cleanup
		return nil
	}}
	platform := routingPlatformSession{runner, make(chan bool, 4)}
	f := newConnectionFixture(t, t.TempDir(), platform)
	t.Cleanup(func() { once.Do(func() { close(cleanup) }) })
	p, err := f.profiles.Import("Fixture", fixtureJSON(t))
	if err != nil || f.manager.Connect(p.ID) != nil {
		t.Fatal("cannot connect", err)
	}
	first := <-started
	r := f.manager.RoutingView().Settings
	r.BypassPackages = []string{"com.example.direct"}
	if err := f.manager.SaveRouting(r, false); err != nil {
		t.Fatal(err)
	}
	view := f.manager.RoutingView()
	if !view.Pending || view.AppliedRevision != first.Revision || f.manager.Snapshot().State != models.Disconnecting {
		t.Fatal("new routes falsely confirmed before cleanup")
	}
	r = view.Settings
	r.BypassPackages = []string{"com.example.direct", "com.example.latest"}
	if err := f.manager.SaveRouting(r, false); err != nil {
		t.Fatal(err)
	}
	select {
	case <-started:
		t.Fatal("replacement preceded cleanup")
	case <-time.After(20 * time.Millisecond):
	}
	once.Do(func() { close(cleanup) })
	select {
	case next := <-started:
		view = f.manager.RoutingView()
		if !slices.Contains(routing.ExcludedPackages(next, routing.Preset()), "com.example.latest") || view.Pending || view.AppliedRevision != next.Revision {
			t.Fatal("latest selection not confirmed")
		}
		if slices.Contains(routing.ExcludedPackages(first, routing.Preset()), "com.example.direct") {
			t.Fatal("first selection mutated")
		}
	case <-time.After(time.Second):
		t.Fatal("no replacement")
	}
	for i := 0; i < 2; i++ {
		if !<-platform.active {
			t.Fatal("foreground released during replacement")
		}
	}
	f.manager.Close()
	if <-platform.active {
		t.Fatal("foreground not released after cleanup")
	}
}

func TestUserDisconnectCancelsRoutingReplacement(t *testing.T) {
	started := make(chan struct{}, 2)
	cleanup := make(chan struct{})
	var once sync.Once
	runner := routingSession{run: func(ctx context.Context, _ vpn.Configuration, update func(models.VPNConnectionSnapshot)) error {
		update(models.VPNConnectionSnapshot{State: models.Connected})
		started <- struct{}{}
		<-ctx.Done()
		<-cleanup
		return nil
	}}
	f := newConnectionFixture(t, t.TempDir(), runner)
	t.Cleanup(func() { once.Do(func() { close(cleanup) }) })
	p, err := f.profiles.Import("Fixture", fixtureJSON(t))
	if err != nil || f.manager.Connect(p.ID) != nil {
		t.Fatal("cannot start", err)
	}
	<-started
	r := f.manager.RoutingView().Settings
	r.RUPreset = false
	if err := f.manager.SaveRouting(r, false); err != nil {
		t.Fatal(err)
	}
	f.manager.Disconnect()
	once.Do(func() { close(cleanup) })
	waitState(t, f.manager, models.Disconnected)
	select {
	case <-started:
		t.Fatal("explicit disconnect overridden")
	default:
	}
}

func TestEquivalentRoutingDoesNotRestartAndFailedCleanupBlocksRestart(t *testing.T) {
	started := make(chan struct{}, 2)
	runner := routingSession{run: func(ctx context.Context, _ vpn.Configuration, update func(models.VPNConnectionSnapshot)) error {
		update(models.VPNConnectionSnapshot{State: models.Connected})
		started <- struct{}{}
		<-ctx.Done()
		return models.NewError("cleanup", "Очистка не подтверждена.")
	}}
	f := newConnectionFixture(t, t.TempDir(), runner)
	p, err := f.profiles.Import("Fixture", fixtureJSON(t))
	if err != nil || f.manager.Connect(p.ID) != nil {
		t.Fatal("cannot connect", err)
	}
	<-started
	r := f.manager.RoutingView().Settings
	r.BypassPackages = []string{"ru.sberbankmobile"}
	if err := f.manager.SaveRouting(r, false); err != nil {
		t.Fatal(err)
	}
	if f.manager.Snapshot().State != models.Connected || f.manager.RoutingView().Pending {
		t.Fatal("equivalent selection restarted VPN")
	}
	r = f.manager.RoutingView().Settings
	r.RUPreset = false
	if err := f.manager.SaveRouting(r, false); err != nil {
		t.Fatal(err)
	}
	waitState(t, f.manager, models.ConnectionError)
	if f.manager.Connect(p.ID) == nil {
		t.Fatal("new tunnel allowed after cleanup failure")
	}
	select {
	case <-started:
		t.Fatal("replacement started despite cleanup failure")
	default:
	}
}

func TestFailedRoutingMigrationPreservesProfilesUntilExplicitReset(t *testing.T) {
	dir := t.TempDir()
	if err := os.Mkdir(filepath.Join(dir, "profiles"), 0700); err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(dir, "profiles", "routing.json")
	raw := []byte("broken fixture")
	if err := os.WriteFile(path, raw, 0600); err != nil {
		t.Fatal(err)
	}
	f := newConnectionFixture(t, dir, routingSession{})
	p, err := f.profiles.Import("Preserved", fixtureJSON(t))
	if err != nil {
		t.Fatal(err)
	}
	view := f.manager.RoutingView()
	if view.Error == nil || len(f.profiles.List()) != 1 {
		t.Fatal("routing corruption hidden profiles")
	}
	if f.manager.SaveRouting(view.Settings, false) == nil || f.manager.Connect(p.ID) == nil {
		t.Fatal("ambiguous routes accepted")
	}
	if err := f.manager.SaveRouting(view.Settings, true); err != nil || f.manager.RoutingView().Error != nil {
		t.Fatal("explicit reset failed", err)
	}
	restarted := newConnectionFixture(t, dir, routingSession{})
	if restarted.manager.RoutingView().Error != nil {
		t.Fatal("reset SQLite settings were replaced by the failed JSON input")
	}
	unchanged, _ := os.ReadFile(path)
	if string(unchanged) != string(raw) {
		t.Fatal("migration input modified")
	}
}

func TestUnsupportedRoutingAndDatabaseFailureDoNotChangeConfirmedSettings(t *testing.T) {
	desktop := newConnectionFixture(t, t.TempDir(), sessionFunc(nil))
	view := desktop.manager.RoutingView()
	appEdit := view.Settings
	appEdit.RUPreset = !appEdit.RUPreset
	if view.Supported || len(view.Preset) != 0 || desktop.manager.SaveRouting(appEdit, false) == nil {
		t.Fatal("desktop advertised app routing")
	}
	f := newConnectionFixture(t, t.TempDir(), routingSession{})
	before := f.manager.RoutingView().Settings
	f.db.Close()
	next := routing.Clone(before)
	next.RUPreset = false
	if f.manager.SaveRouting(next, false) == nil || !reflect.DeepEqual(before, f.manager.RoutingView().Settings) {
		t.Fatal("unsaved settings published")
	}
}

func TestIPRoutePresetReplacesAndRestoresSessionRoutes(t *testing.T) {
	configs := make(chan vpn.Configuration, 3)
	runner := sessionFunc(func(ctx context.Context, config vpn.Configuration, update func(models.VPNConnectionSnapshot)) error {
		update(models.VPNConnectionSnapshot{State: models.Connected})
		configs <- config
		<-ctx.Done()
		return nil
	})
	dir := t.TempDir()
	f := newConnectionFixture(t, dir, runner)
	profile, err := f.profiles.Import("Fixture", fixtureJSON(t))
	if err != nil {
		t.Fatal(err)
	}
	original, err := f.profiles.Configuration(profile.ID)
	if err != nil {
		t.Fatal(err)
	}
	if err := f.manager.Connect(profile.ID); err != nil {
		t.Fatal(err)
	}
	awaitConfig := func() vpn.Configuration {
		t.Helper()
		select {
		case config := <-configs:
			return config
		case <-time.After(3 * time.Second):
			t.Fatal("no tunnel started")
			return vpn.Configuration{}
		}
	}
	custom := awaitConfig()
	if len(custom.TunnelRoutesV4) != 3778 || len(custom.TunnelRoutesV6) != 2609 ||
		!slices.Contains(custom.TunnelRoutesV4, "8.8.8.0/24") ||
		!slices.Contains(custom.TunnelRoutesV6, "2001:4860::/32") {
		t.Fatal("session did not receive both complete preset lists")
	}
	raw, err := json.Marshal(custom)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := vpn.Decode(raw); err != nil {
		t.Fatalf("VPN core rejected the preset: %v", err)
	}
	settings := f.manager.RoutingView().Settings
	settings.IPRoutePreset = false
	if err := f.manager.SaveRouting(settings, false); err != nil {
		t.Fatal(err)
	}
	restored := awaitConfig()
	if !slices.Equal(restored.TunnelRoutesV4, original.TunnelRoutesV4) ||
		!slices.Equal(restored.TunnelRoutesV6, original.TunnelRoutesV6) {
		t.Fatal("disabling the preset did not restore the original routes")
	}
	if saved := newConnectionFixture(t, dir, runner).manager.RoutingView().Settings; saved.IPRoutePreset {
		t.Fatal("explicitly disabling the IP route preset did not persist")
	}
}
