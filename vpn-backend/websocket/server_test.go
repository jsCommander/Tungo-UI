package websocket_test

import (
	"context"
	"crypto/ecdh"
	"encoding/base64"
	"encoding/json"
	"net"
	"net/http"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	ws "github.com/coder/websocket"
	"tungo-app/vpn-backend/controllers"
	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/websocket"
)

type apiClient struct {
	conn     *ws.Conn
	next     uint64
	ctx      context.Context
	manifest websocket.Manifest
	stop     func()
}

func startAPI(t *testing.T, dir string, wrappers ...func(net.Listener) net.Listener) *apiClient {
	t.Helper()
	db, err := database.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	controller, err := controllers.New(db, nil, true)
	if err != nil {
		db.Close()
		t.Fatal(err)
	}
	server, err := websocket.New(controller)
	if err != nil {
		controller.Close()
		db.Close()
		t.Fatal(err)
	}
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		server.Close()
		db.Close()
		t.Fatal(err)
	}
	if len(wrappers) > 0 {
		listener = wrappers[0](listener)
	}
	ctx, cancel := context.WithTimeout(t.Context(), 10*time.Second)
	done := make(chan error, 1)
	go func() { done <- server.Serve(ctx, listener) }()
	manifest := server.Manifest(listener)
	header := http.Header{"Authorization": []string{"Bearer " + manifest.Token}}
	conn, _, err := ws.Dial(ctx, manifest.Endpoint, &ws.DialOptions{HTTPHeader: header})
	if err != nil {
		cancel()
		<-done
		db.Close()
		t.Fatal(err)
	}
	var once sync.Once
	stop := func() {
		once.Do(func() {
			conn.CloseNow()
			cancel()
			if err := <-done; err != nil {
				t.Error(err)
			}
			db.Close()
		})
	}
	t.Cleanup(stop)
	client := &apiClient{conn: conn, ctx: ctx, manifest: manifest, stop: stop}
	reply := client.request(t, "hello", map[string]any{"api_version": websocket.Version})
	if reply.Status != "ok" {
		t.Fatal("hello rejected")
	}
	return client
}

func TestAPIProfilesPreferencesAndJournalSurviveBackendRestart(t *testing.T) {
	dir := t.TempDir()
	first := startAPI(t, dir)
	if reply := first.request(t, "import_profile", map[string]any{"name": "Preserved", "content": profileFixture(t)}); reply.Status != "ok" {
		t.Fatal("import failed")
	}
	if reply := first.request(t, "record_events", map[string]any{"events": []models.ClientEvent{{ID: "persisted-ui-event", Code: "app_opened"}}}); reply.Status != "ok" {
		t.Fatal("event failed")
	}
	settings := models.AppSettings{ThemeMode: "system", UIScale: 1}
	settings.ThemeMode = "dark"
	if reply := first.request(t, "set_settings", map[string]any{"settings": settings}); reply.Status != "ok" {
		t.Fatal("settings failed")
	}
	first.stop()
	second := startAPI(t, dir)
	reply := second.request(t, "get_view", map[string]any{})
	var view websocket.View
	if err := json.Unmarshal(reply.Body, &view); err != nil {
		t.Fatal(err)
	}
	if len(view.View.Profiles) != 1 || view.View.Profiles[0].Name != "Preserved" || view.View.Settings.ThemeMode != "dark" {
		t.Fatal("persistent application data lost")
	}
	reply = second.request(t, "query_logs", map[string]any{"query": models.LogQuery{Source: "UI"}})
	var page models.LogPage
	if err := json.Unmarshal(reply.Body, &page); err != nil || len(page.Entries) != 1 || page.Entries[0].ClientID != "persisted-ui-event" {
		t.Fatal("journal lost across backend restart", err)
	}
}

func TestAPIShutdownDeliversAcknowledgementBeforeClosingTransport(t *testing.T) {
	client := startAPI(t, t.TempDir())
	reply := client.request(t, "shutdown", map[string]any{})
	if reply.Status != "ok" || string(reply.Body) != "{}" {
		t.Fatal("shutdown acknowledgement lost", reply.Status)
	}
	client.stop()
}

// Hold only the observer's network writes, so several real API publications
// coalesce before that observer can receive them. No server internals are used.
type writeBarrier struct {
	enabled     atomic.Bool
	entered     chan struct{}
	release     chan struct{}
	enterOnce   sync.Once
	releaseOnce sync.Once
}

func (b *writeBarrier) open() { b.releaseOnce.Do(func() { close(b.release) }) }

type gatedConnection struct {
	net.Conn
	barrier *writeBarrier
}

func (c *gatedConnection) Write(data []byte) (int, error) {
	if c.barrier.enabled.Load() {
		c.barrier.enterOnce.Do(func() { close(c.barrier.entered) })
		<-c.barrier.release
	}
	return c.Conn.Write(data)
}

type gatedListener struct {
	net.Listener
	barrier  *writeBarrier
	accepted bool
}

func (l *gatedListener) Accept() (net.Conn, error) {
	conn, err := l.Listener.Accept()
	if err == nil && !l.accepted {
		l.accepted = true
		return &gatedConnection{conn, l.barrier}, nil
	}
	return conn, err
}

func TestCoalescedStateDoesNotLoseUndeliveredJournal(t *testing.T) {
	barrier := &writeBarrier{entered: make(chan struct{}), release: make(chan struct{})}
	defer barrier.open()
	observer := startAPI(t, t.TempDir(), func(listener net.Listener) net.Listener { return &gatedListener{Listener: listener, barrier: barrier} })
	header := http.Header{"Authorization": []string{"Bearer " + observer.manifest.Token}}
	conn, _, err := ws.Dial(observer.ctx, observer.manifest.Endpoint, &ws.DialOptions{HTTPHeader: header})
	if err != nil {
		t.Fatal(err)
	}
	defer conn.CloseNow()
	actor := &apiClient{conn: conn, ctx: observer.ctx}
	if actor.request(t, "hello", map[string]any{"api_version": websocket.Version}).Status != "ok" {
		t.Fatal("actor rejected")
	}
	barrier.enabled.Store(true)
	if actor.request(t, "record_events", map[string]any{"events": []models.ClientEvent{{ID: "before-stall", Code: "app_opened"}}}).Status != "ok" {
		t.Fatal("first event rejected")
	}
	select {
	case <-barrier.entered:
	case <-time.After(time.Second):
		t.Fatal("observer network was not stalled")
	}
	if actor.request(t, "record_events", map[string]any{"events": []models.ClientEvent{{ID: "during-stall", Code: "profile_import_opened"}}}).Status != "ok" {
		t.Fatal("second event rejected")
	}
	settings := models.AppSettings{ThemeMode: "system", UIScale: 1}
	settings.ThemeMode = "dark"
	if actor.request(t, "set_settings", map[string]any{"settings": settings}).Status != "ok" {
		t.Fatal("settings rejected")
	}
	// This response also confirms that the preceding command was published.
	if actor.request(t, "get_view", map[string]any{}).Status != "ok" {
		t.Fatal("state unavailable")
	}
	barrier.open()
	var knownRevision uint64
	var knownLogs []models.LogEntry
	for {
		_, raw, err := observer.conn.Read(observer.ctx)
		if err != nil {
			t.Fatal(err)
		}
		var message websocket.Message
		if json.Unmarshal(raw, &message) != nil || message.Type != "event" {
			continue
		}
		var view websocket.View
		if err := json.Unmarshal(message.Body, &view); err != nil {
			t.Fatal(err)
		}
		if view.View.Logs != nil || view.View.LogRevision != knownRevision {
			knownLogs = view.View.Logs
		}
		knownRevision = view.View.LogRevision
		if view.View.Settings.Revision == 1 {
			found := false
			for _, entry := range knownLogs {
				if entry.ClientID == "during-stall" {
					found = true
				}
			}
			if !found {
				t.Fatal("state coalescing discarded the journal update")
			}
			break
		}
	}
}

func (c *apiClient) request(t *testing.T, command string, body any) websocket.Message {
	t.Helper()
	c.next++
	raw, err := json.Marshal(body)
	if err != nil {
		t.Fatal(err)
	}
	message, err := json.Marshal(websocket.Message{Type: "request", ID: c.next, Command: command, Body: raw})
	if err != nil {
		t.Fatal(err)
	}
	if err := c.conn.Write(c.ctx, ws.MessageText, message); err != nil {
		t.Fatal(err)
	}
	for {
		_, raw, err := c.conn.Read(c.ctx)
		if err != nil {
			t.Fatal(err)
		}
		var reply websocket.Message
		if err := json.Unmarshal(raw, &reply); err != nil {
			t.Fatal(err)
		}
		if reply.Type == "response" && reply.ID == c.next {
			return reply
		}
	}
}

func profileFixture(t *testing.T) string {
	t.Helper()
	private := make([]byte, 32)
	private[0] = 7
	key, err := ecdh.X25519().NewPrivateKey(private)
	if err != nil {
		t.Fatal(err)
	}
	public := base64.StdEncoding.EncodeToString(key.PublicKey().Bytes())
	return `{"ClientID":1,"Protocol":"wss","ClientPrivateKey":"` + base64.StdEncoding.EncodeToString(private) + `","ClientPublicKey":"` + public + `","X25519PublicKey":"` + public + `","WSSettings":{"TunName":"tun0","Server":{"Domain":"example.invalid"},"Port":443,"IPv4Subnet":"10.42.0.0/24","DialTimeout":"5s"}}`
}

func TestAPISeparatesProfilesConnectionJournalAndPreferences(t *testing.T) {
	dir := t.TempDir()
	client := startAPI(t, dir)
	imported := client.request(t, "import_profile", map[string]any{"name": "Fixture", "content": profileFixture(t)})
	if imported.Status != "ok" {
		t.Fatal("profile import rejected")
	}
	var info struct {
		ID string `json:"profile_id"`
	}
	if err := json.Unmarshal(imported.Body, &info); err != nil || info.ID == "" {
		t.Fatal("missing profile ID")
	}
	reply := client.request(t, "connect", map[string]any{"profile_id": info.ID})
	if reply.Status != "failed" || !strings.Contains(string(reply.Body), "test_profile") {
		t.Fatal("test API attempted real VPN")
	}
	reply = client.request(t, "record_events", map[string]any{"events": []models.ClientEvent{{ID: "ui-event-1", Code: "app_opened"}}})
	if reply.Status != "ok" {
		t.Fatal("UI event rejected")
	}
	reply = client.request(t, "record_events", map[string]any{"events": []models.ClientEvent{{ID: "unsafe", Code: "private-config-do-not-copy"}}})
	if reply.Status != "failed" || strings.Contains(string(reply.Body), "private-config") {
		t.Fatal("unsafe event boundary")
	}
	reply = client.request(t, "query_logs", map[string]any{"query": models.LogQuery{Search: "интерфейс", Source: "UI", Limit: 1}})
	var page models.LogPage
	if err := json.Unmarshal(reply.Body, &page); err != nil || reply.Status != "ok" || len(page.Entries) != 1 || page.Entries[0].ClientID != "ui-event-1" {
		t.Fatal("journal query failed", err)
	}
	settings := models.AppSettings{ThemeMode: "system", UIScale: 1}
	settings.ThemeMode = "dark"
	settings.SelectedProfileID = info.ID
	reply = client.request(t, "set_settings", map[string]any{"settings": settings})
	if reply.Status != "ok" {
		t.Fatal("preferences not saved")
	}
	reply = client.request(t, "get_view", map[string]any{})
	var view websocket.View
	if err := json.Unmarshal(reply.Body, &view); err != nil {
		t.Fatal(err)
	}
	if len(view.View.Profiles) != 1 || view.View.Settings.ThemeMode != "dark" || view.View.Snapshot.State != models.Disconnected || view.View.LogRevision == 0 {
		t.Fatal("features not composed into authoritative state")
	}
	if strings.Contains(string(reply.Body), "ClientPrivateKey") || strings.Contains(string(reply.Body), "X25519PublicKey") {
		t.Fatal("state exposed configuration")
	}
	reply = client.request(t, "delete_profile", map[string]any{"profile_id": info.ID})
	if reply.Status != "ok" {
		t.Fatal("profile deletion rejected")
	}
	reply = client.request(t, "clear_logs", map[string]any{})
	if reply.Status != "ok" {
		t.Fatal("journal clear rejected")
	}
	reply = client.request(t, "query_logs", map[string]any{"query": models.LogQuery{}})
	if err := json.Unmarshal(reply.Body, &page); err != nil || len(page.Entries) != 0 {
		t.Fatal("deleted journal still visible")
	}
}
