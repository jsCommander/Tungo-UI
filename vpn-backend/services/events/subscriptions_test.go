package events_test

import (
	"context"
	"encoding/json"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"

	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/events"
)

func TestRestartSupersedesDelayedTraffic(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		ctx, cancel := context.WithCancel(t.Context())
		defer cancel()
		bus := events.New(ctx, "instance")
		go bus.Run()
		bus.Ready()
		stream, leave := bus.Subscribe(ctx)
		defer leave()
		bus.Traffic.Publish(events.Traffic{SessionID: "session", VPNConnectionStats: models.VPNConnectionStats{RXRate: 42}})
		synctest.Wait()
		bus.Traffic.Invalidate()
		bus.Connection.Publish(models.AppConnectionView{VPNConnectionSnapshot: models.VPNConnectionSnapshot{State: models.Restarting, SessionID: "session"}})
		time.Sleep(2 * time.Second)
		synctest.Wait()
		if len(stream) != 1 {
			t.Fatal("delayed traffic overwrote the new connection state")
		}
		var msg struct{ Event string }
		if json.Unmarshal(<-stream, &msg) != nil || msg.Event != "connection" {
			t.Fatal("missing connection event")
		}
	})
}

func TestPublishDuringInitialRead(t *testing.T) {
	ctx, cancel := context.WithTimeout(t.Context(), 3*time.Second)
	defer cancel()
	bus := events.New(ctx, "instance")
	reading, resume := make(chan struct{}), make(chan struct{})
	var reads atomic.Int32
	bus.Journal.BindValue(func() models.JournalStatus {
		if reads.Add(1) == 1 {
			close(reading)
			select {
			case <-resume:
			case <-ctx.Done():
			}
			return models.JournalStatus{Revision: 1}
		}
		return models.JournalStatus{Revision: 3}
	})
	bus.Connection.BindValue(func() models.AppConnectionView { return models.AppConnectionView{} })
	go bus.Run()
	bus.Ready()
	stream, leave := bus.Subscribe(ctx)
	defer leave()
	select {
	case <-reading:
	case <-ctx.Done():
		t.Fatal("initial read did not start")
	}
	bus.Journal.Publish(models.JournalStatus{Revision: 2})
	bus.Journal.Publish(models.JournalStatus{Revision: 3})
	close(resume)
	expect := func(stream <-chan []byte, name string, revision uint64) {
		t.Helper()
		select {
		case raw := <-stream:
			var msg struct {
				Event      string
				Data       models.JournalStatus
				InstanceID string `json:"instance_id"`
			}
			if json.Unmarshal(raw, &msg) != nil || msg.Event != name || msg.Data.Revision != revision ||
				(name == "connection") != (msg.InstanceID == "instance") {
				t.Fatalf("unexpected %s event: %s", name, raw)
			}
		case <-ctx.Done():
			t.Fatalf("missing %s event", name)
		}
	}
	expect(stream, "journal", 1)
	expect(stream, "connection", 0)
	expect(stream, "journal", 3)
	if reads.Load() != 1 {
		t.Fatal("publishing ready data re-read the service")
	}
	late, leaveLate := bus.Subscribe(ctx)
	defer leaveLate()
	expect(late, "journal", 3)
	expect(late, "connection", 0)
	if reads.Load() != 2 {
		t.Fatal("late subscriber did not read current data")
	}
}
