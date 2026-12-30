package httpapi

import (
	"context"
	"errors"
	"sync"
	"testing"
	"time"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/internal/testprofile"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/events"
)

func TestBlockedJournalReadAllowsDisconnectAndDrainsOnShutdown(t *testing.T) {
	db, err := database.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	runner := &recoveryRunner{connected: make(chan struct{})}
	app, err := NewApplication(db, runner, false, events.New(t.Context(), "test"))
	if err != nil {
		t.Fatal(err)
	}
	defer app.Close()
	p, err := app.profiles.Import("Concurrent", testprofile.JSON(t))
	if err != nil {
		t.Fatal(err)
	}
	if err := app.connection.Connect(p.ID); err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
	defer cancel()
	select {
	case <-runner.connected:
	case <-ctx.Done():
		t.Fatal("runner did not connect")
	}
	// Hold every reader on a real SQLite cursor so query_journal cannot finish.
	ready := make(chan struct{}, 4)
	release := make(chan struct{})
	unblock := sync.OnceFunc(func() { close(release) })
	var exports sync.WaitGroup
	defer exports.Wait()
	defer unblock()
	for range cap(ready) {
		exports.Go(func() {
			held := false
			err := db.WalkJournal(ctx, models.JournalQuery{}, func(models.JournalEntry) error {
				if !held {
					held = true
					ready <- struct{}{}
					select {
					case <-release:
					case <-ctx.Done():
						return ctx.Err()
					}
				}
				return nil
			})
			if err != nil {
				t.Error(err)
			}
		})
	}
	for range cap(ready) {
		select {
		case <-ready:
		case <-ctx.Done():
			t.Fatal("exports did not start")
		}
	}
	run := func(command string) <-chan Result {
		done := make(chan Result, 1)
		go func() { done <- app.Execute(command, Arguments{}) }()
		return done
	}
	read := run("query_journal")
	for ctx.Err() == nil && app.lifetime.TryLock() {
		app.lifetime.Unlock()
		time.Sleep(time.Millisecond)
	}
	select {
	case result := <-run("disconnect"):
		if result.Status != "accepted" {
			t.Fatal(result.Status)
		}
	case <-time.After(time.Second):
		t.Fatal("disconnect waited for a journal reader")
	}
	shutdown := run("shutdown")
	for ctx.Err() == nil && app.lifetime.TryRLock() {
		app.lifetime.RUnlock()
		time.Sleep(time.Millisecond)
	}
	if app.Execute("get_sessions", Arguments{}).Status != "failed" {
		t.Fatal("accepted a new command while draining")
	}
	select {
	case <-shutdown:
		t.Fatal("shutdown returned with a pending journal read")
	default:
	}
	unblock()
	for _, result := range []<-chan Result{read, shutdown} {
		select {
		case r := <-result:
			if r.Status != "ok" {
				t.Fatal(r.Status)
			}
		case <-ctx.Done():
			t.Fatal(ctx.Err())
		}
	}
}

func TestConnectAndDeleteUseTheSameSQLiteProfile(t *testing.T) {
	db, err := database.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	app, err := NewApplication(db, &recoveryRunner{connected: make(chan struct{})}, false, events.New(t.Context(), "test"))
	if err != nil {
		t.Fatal(err)
	}
	defer app.Close()
	p, err := app.profiles.Import("Race", testprofile.JSON(t))
	if err != nil {
		t.Fatal(err)
	}
	start := make(chan struct{})
	remove := make(chan Result, 1)
	go func() {
		<-start
		remove <- app.Execute("delete_profile", Arguments{ProfileID: p.ID})
	}()
	close(start)
	connect := app.Execute("connect", Arguments{ProfileID: p.ID})
	deleted := <-remove
	var failure *models.AppError
	switch {
	case connect.Status == "accepted":
		if !errors.As(resultError(deleted), &failure) || failure.Code != "busy" {
			t.Fatal("active profile was not protected")
		}
		if _, err := app.profiles.Update(p.ID, "Changed", nil); !errors.As(err, &failure) || failure.Code != "busy" {
			t.Fatal("active profile was editable")
		}
	case deleted.Status == "ok":
		if !errors.As(resultError(connect), &failure) || failure.Code != "profile_missing" {
			t.Fatal("deleted profile was usable")
		}
		if history, err := db.Sessions(10); err != nil || len(history) != 0 {
			t.Fatal("failed connection left a session", err)
		}
	default:
		t.Fatal("neither operation committed")
	}
}

func resultError(r Result) error {
	err, _ := r.Value.(error)
	return err
}
