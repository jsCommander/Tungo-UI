package httpapi_test

import (
	"bytes"
	"context"
	"os"
	"path/filepath"
	"testing"

	"tungo-app/vpn-backend/httpapi"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
)

func TestStartupSubscription(t *testing.T) {
	for _, scenario := range []string{"ready", "failure", "shutdown"} {
		t.Run(scenario, func(t *testing.T) {
			server, err := httpapi.New(t.TempDir(), nil, true)
			if err != nil {
				t.Fatal(err)
			}
			entered, resume := make(chan struct{}), make(chan struct{})
			server.ConfigurePlatform(func(ctx context.Context, app *httpapi.Application) error {
				app.RecordPlatformEvent(journal.PlatformEntry("info", "ANDROID", "Platform initialization started"))
				close(entered)
				select {
				case <-ctx.Done():
					return ctx.Err()
				case <-resume:
					if scenario == "failure" {
						return models.NewError("storage", "private detail")
					}
					return nil
				}
			})
			client := serveAPI(t, server)
			select {
			case <-entered:
			case <-client.ctx.Done():
				t.Fatal(client.ctx.Err())
			}
			conn := client.dial(t)
			first := readEvent(t, client.ctx, conn)
			if string(first["event"]) != `"startup"` || string(first["data"]) != `"platform"` {
				t.Fatal("late subscriber missed the current platform stage")
			}
			if client.request(t, "POST", "/connect", nil).Status != 503 ||
				client.request(t, "GET", "/journal", nil).Status != 503 ||
				client.request(t, "GET", "/sessions", nil).Status != 503 {
				t.Fatal("application exposed before platform initialization")
			}
			if scenario == "shutdown" {
				if client.request(t, "POST", "/shutdown", nil).Status != 200 {
					t.Fatal("startup cancellation failed")
				}
				client.stop()
				return
			}
			close(resume)
			if scenario == "failure" {
				next := readEvent(t, client.ctx, conn)
				if string(next["event"]) != `"startup"` || string(next["data"]) != `"failed"` || string(next["error"]) != `{"code":230}` {
					t.Fatal("expected numeric initialization failure")
				}
				return
			}
			initial := client.initial(t, conn)
			reconnected := client.initial(t, client.dial(t))
			if !bytes.Equal(initial["connection"], reconnected["connection"]) {
				t.Fatal("reconnection returned a different VPN state")
			}
			page := client.request(t, "GET", "/journal?component=ANDROID", nil)
			if page.Status != 200 || !bytes.Contains(page.Body, []byte("Platform initialization started")) {
				t.Fatal("journal lost an event recorded before the first snapshot")
			}
		})
	}
}

func TestStorageFailureSkipsPlatform(t *testing.T) {
	path := filepath.Join(t.TempDir(), "not-a-directory")
	if err := os.WriteFile(path, nil, 0600); err != nil {
		t.Fatal(err)
	}
	server, err := httpapi.New(path, nil, true)
	if err != nil {
		t.Fatal(err)
	}
	server.ConfigurePlatform(func(context.Context, *httpapi.Application) error {
		t.Error("platform initialized without a database")
		return nil
	})
	client := serveAPI(t, server)
	conn := client.dial(t)
	for {
		msg := readEvent(t, client.ctx, conn)
		if string(msg["data"]) == `"failed"` && string(msg["error"]) == `{"code":230}` {
			return
		}
		if string(msg["event"]) != `"startup"` {
			t.Fatal("failed storage published service data")
		}
	}
}
