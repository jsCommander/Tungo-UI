package journal

import (
	"context"
	"encoding/json"
	"testing"
	"testing/synctest"
	"time"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/events"
	"tungo-app/vpn-backend/utils"
)

func TestRetentionCutoff(t *testing.T) {
	for now, want := range map[string]string{
		"2026-04-30T12:34:56Z":      "2026-02-28T12:34:56Z",
		"2024-04-30T12:34:56Z":      "2024-02-29T12:34:56Z",
		"2026-01-31T12:34:56Z":      "2025-11-30T12:34:56Z",
		"2026-03-01T01:00:00+03:00": "2025-12-28T22:00:00Z",
	} {
		at, err := time.Parse(time.RFC3339, now)
		if err != nil {
			t.Fatal(err)
		}
		if got := retentionCutoff(at).Format(time.RFC3339); got != want {
			t.Errorf("%s: got %s, want %s", now, got, want)
		}
	}
}

func TestRetentionTimeoutRetryAndShutdown(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		start := time.Now()
		var attempts []time.Duration
		changes := 0
		stop := startRetention(func(ctx context.Context, _ time.Time, _ int) (int64, error) {
			attempts = append(attempts, time.Since(start))
			if len(attempts) == 2 {
				return 500, ctx.Err()
			}
			<-ctx.Done()
			return 0, ctx.Err()
		}, func() { changes++ })
		const retry = time.Minute + 500*time.Millisecond
		const next = retry + 100*time.Millisecond
		time.Sleep(next)
		synctest.Wait()
		stop()
		if len(attempts) != 3 || attempts[0] != 0 || attempts[1] != retry || attempts[2] != next || changes != 1 {
			t.Errorf("unexpected retention schedule: attempts=%v changes=%d", attempts, changes)
		}
		if time.Since(start) != next {
			t.Error("shutdown did not cancel the active batch immediately")
		}
	})
}

func TestRetentionDrainsBacklogAndStops(t *testing.T) {
	db, err := database.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	j, err := New(db, "test")
	if err != nil {
		t.Fatal(err)
	}
	expired := utils.UTCTimestamp(time.Now().AddDate(0, -3, 0))
	entries := make([]models.JournalEntry, 501)
	for i := range entries {
		entries[i] = models.JournalEntry{Time: expired, Level: "info", Source: "UI"}
	}
	j.RecordDiagnostics(entries...)
	j.Append(NewEntry("warn", "Recent warning"))
	before, reset, _ := j.Status()
	bus := events.New(t.Context(), "test")
	j.Changes = &bus.Journal
	go bus.Run()
	bus.Ready()
	stream, unsubscribe := bus.Subscribe(t.Context())
	defer unsubscribe()
	stop := j.StartRetention()
	defer stop()
	deadline := time.After(5 * time.Second)
	for {
		select {
		case raw := <-stream:
			var msg struct {
				Event string
				Data  models.JournalStatus
			}
			if json.Unmarshal(raw, &msg) != nil || msg.Event != "journal" {
				t.Fatal("invalid journal event")
			}
			if msg.Data.Revision < before+2 {
				continue
			}
		case <-deadline:
			t.Fatal("retention did not finish both batches")
		}
		if revision, _, _ := j.Status(); revision >= before+2 {
			break
		}
	}
	stop()
	after, newReset, _ := j.Status()
	page, err := j.Query(models.JournalQuery{})
	if err != nil || len(page.Entries) != 1 || page.Entries[0].Message != "Recent warning" || after != before+2 || newReset != reset {
		t.Fatalf("unexpected journal after retention: %+v, %v", page, err)
	}
}
