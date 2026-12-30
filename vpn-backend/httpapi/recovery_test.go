package httpapi

import (
	"context"
	"os"
	"os/exec"
	"strings"
	"testing"
	"time"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/internal/testprofile"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/events"
	"tungo-app/vpn-backend/services/vpnconnection"
	"tungo/vpn"
)

type recoveryRunner struct {
	connected   chan struct{}
	timeoutOnce bool
}

func (r *recoveryRunner) Run(ctx context.Context, _ vpn.Configuration, update func(models.VPNConnectionSnapshot)) error {
	if r.timeoutOnce {
		r.timeoutOnce = false
		return models.NewError("connection_timeout", "Restored tunnel timed out")
	}
	update(models.VPNConnectionSnapshot{State: models.Connected})
	close(r.connected)
	<-ctx.Done()
	return nil
}

func TestAndroidRecoveryAfterProcessExit(t *testing.T) {
	dir := os.Getenv("TUNGO_TEST_RECOVERY_DIR")
	child := dir != ""
	if !child {
		dir = t.TempDir()
		exe, err := os.Executable()
		if err != nil {
			t.Fatal(err)
		}
		cmd := exec.CommandContext(t.Context(), exe, "-test.run=^TestAndroidRecoveryAfterProcessExit$")
		cmd.Env = append(os.Environ(), "TUNGO_TEST_RECOVERY_DIR="+dir)
		if output, err := cmd.CombinedOutput(); err != nil {
			t.Fatalf("previous process: %v: %s", err, output)
		}
	}
	db, err := database.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	runner := &recoveryRunner{connected: make(chan struct{}), timeoutOnce: !child}
	app, err := NewApplication(db, runner, false, events.New(t.Context(), "test"))
	if err != nil {
		t.Fatal(err)
	}
	defer app.Close()
	app.EnableRecovery()
	if child {
		p, err := app.profiles.Import("Recovery fixture", testprofile.JSON(t))
		if err != nil {
			t.Fatal(err)
		}
		if err := app.connection.Connect(p.ID); err != nil {
			t.Fatal(err)
		}
	} else {
		if !db.InterruptedOnOpen() || app.connection.Snapshot().State != models.Disconnected {
			t.Fatal("opening the database must not initiate a connection")
		}
		if !app.RestoreInterrupted() || !app.RestoreInterrupted() {
			t.Fatal("sticky restart did not leave one active session")
		}
	}
	select {
	case <-runner.connected:
	case <-time.After(3 * time.Second):
		t.Fatal("runner did not connect")
	}
	if child {
		// Skip all cleanup just as a killed :vpn process would.
		os.Exit(0)
	}
	history, err := db.Sessions(10)
	if err != nil || len(history) != 2 || history[0].ProfileID != history[1].ProfileID ||
		history[0].ID == history[1].ID || history[1].State != "interrupted" {
		t.Fatal("expected a fresh session with the interrupted profile", err)
	}
	app.Disconnect()
	app.connection.Close()
	if app.RestoreInterrupted() {
		t.Fatal("manual disconnect must supersede a late restart")
	}
	var log strings.Builder
	if err := app.journal.ExportPeriod(t.Context(), "all", &log); err != nil {
		t.Fatal(err)
	}
	for _, line := range strings.Split(log.String(), "\n") {
		if strings.Contains(line, "recovery") || strings.Contains(line, "interrupted") || strings.Contains(line, "VPN connected") {
			t.Log(line)
		}
	}
	for message, count := range map[string]int{
		"TunGo backend started: version=" + vpnconnection.ServiceVersion:            2,
		"waiting for the network process · version=" + vpnconnection.ServiceVersion: 2,
		"VPN recovery request saved":                         2,
		"Previous VPN session was interrupted":               1,
		"VPN recovery started after Android service restart": 1,
		"VPN recovery request cleared":                       1,
	} {
		if strings.Count(log.String(), message) != count {
			t.Fatalf("unexpected count of %q in exported journal", message)
		}
	}
}
