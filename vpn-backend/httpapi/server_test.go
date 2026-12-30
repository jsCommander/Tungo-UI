package httpapi_test

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net"
	"net/http"
	"net/url"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	ws "github.com/coder/websocket"
	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/httpapi"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/utils"
	"tungo/vpn"
)

type apiClient struct {
	ctx        context.Context
	connection utils.TungoInstanceLockInfo
	stop       func()
}

func startAPI(t *testing.T, dir string, wrappers ...func(net.Listener) net.Listener) *apiClient {
	t.Helper()
	db, err := database.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	controller, err := httpapi.NewApplication(db, nil, true)
	if err != nil {
		t.Fatal(err)
	}
	return serveAPI(t, controller, wrappers...)
}

func serveAPI(t *testing.T, controller *httpapi.Application, wrappers ...func(net.Listener) net.Listener) *apiClient {
	t.Helper()
	server, err := httpapi.New(controller)
	if err != nil {
		controller.Close()
		t.Fatal(err)
	}
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		server.Close()
		t.Fatal(err)
	}
	if len(wrappers) > 0 {
		listener = wrappers[0](listener)
	}
	ctx, cancel := context.WithTimeout(t.Context(), 10*time.Second)
	done := make(chan error, 1)
	go func() { done <- server.Serve(ctx, listener) }()
	connection := server.InstanceLockInfo(listener)
	var once sync.Once
	stop := func() {
		once.Do(func() {
			cancel()
			if err := <-done; err != nil {
				t.Error(err)
			}
		})
	}
	t.Cleanup(stop)
	return &apiClient{ctx: ctx, connection: connection, stop: stop}
}

type powerTestRunner struct {
	allowConnect chan struct{}
	connected    chan struct{}
	stopped      chan struct{}
	allowCleanup chan struct{}
}

func (r powerTestRunner) Run(ctx context.Context, _ vpn.Configuration, update func(models.VPNConnectionSnapshot)) error {
	select {
	case <-ctx.Done():
	case <-r.allowConnect:
		update(models.VPNConnectionSnapshot{State: models.Connected})
		close(r.connected)
		<-ctx.Done()
	}
	close(r.stopped)
	<-r.allowCleanup
	return nil
}

func TestPowerRepliesReportStateAndDisconnectStopsTheCurrentAttempt(t *testing.T) {
	for _, phase := range []models.VPNConnectionState{models.Connecting, models.Connected} {
		t.Run(string(phase), func(t *testing.T) {
			runner := powerTestRunner{
				allowConnect: make(chan struct{}),
				connected:    make(chan struct{}),
				stopped:      make(chan struct{}),
				allowCleanup: make(chan struct{}),
			}
			app := newApplication(t, runner, false)
			if app.Execute("import_profile", httpapi.Arguments{Name: "Fixture", Content: fixture(t)}).Status != "ok" {
				t.Fatal("import failed")
			}
			client := serveAPI(t, app)
			t.Cleanup(func() { close(runner.allowCleanup) })
			profile := appView(t, app).Profiles[0].ID

			reply := client.request(t, "POST", "/connect", map[string]any{"profile_id": profile})
			var started httpapi.Snapshot
			if err := json.Unmarshal(reply.Body, &started); err != nil || reply.Status != http.StatusAccepted ||
				started.View.Snapshot.State != models.Connecting || started.InstanceID == "" {
				t.Fatalf("connect did not return the pending snapshot: status=%d, state=%s, error=%v", reply.Status, started.View.Snapshot.State, err)
			}
			if phase == models.Connected {
				close(runner.allowConnect)
				select {
				case <-runner.connected:
				case <-client.ctx.Done():
					t.Fatal("fixture did not connect")
				}
			}

			reply = client.request(t, "POST", "/disconnect", nil)
			var stopped httpapi.Snapshot
			if err := json.Unmarshal(reply.Body, &stopped); err != nil || reply.Status != http.StatusAccepted ||
				stopped.View.Snapshot.State != models.Disconnecting || stopped.InstanceID != started.InstanceID ||
				stopped.Revision <= started.Revision || stopped.View.Snapshot.SessionID != started.View.Snapshot.SessionID {
				t.Fatalf("disconnect did not report cleanup of the same session: status=%d, state=%s, error=%v", reply.Status, stopped.View.Snapshot.State, err)
			}
			select {
			case <-runner.stopped:
			case <-client.ctx.Done():
				t.Fatal("disconnect did not stop the tunnel runner")
			}
		})
	}
}

func TestAPIProfilesPreferencesAndJournalSurviveBackendRestart(t *testing.T) {
	dir := t.TempDir()
	first := startAPI(t, dir)
	if reply := first.request(t, "POST", "/profiles", map[string]any{"name": "Preserved", "content": fixture(t)}); reply.Status != 200 {
		t.Fatal("import failed")
	}
	if reply := first.request(t, "POST", "/journal/events", map[string]any{"events": []models.ClientEvent{{ID: "persisted-ui-event", Code: "app_opened"}}}); reply.Status != 200 {
		t.Fatal("event failed")
	}
	settings := models.AppSettings{ThemeMode: "system", UIScale: 1}
	settings.ThemeMode = "dark"
	if reply := first.request(t, "PUT", "/settings", map[string]any{"settings": settings}); reply.Status != 200 {
		t.Fatal("settings failed")
	}
	first.stop()
	second := startAPI(t, dir)
	reply := second.request(t, "GET", "/state", nil)
	var view httpapi.Snapshot
	if err := json.Unmarshal(reply.Body, &view); err != nil {
		t.Fatal(err)
	}
	if len(view.View.Profiles) != 1 || view.View.Profiles[0].Name != "Preserved" || view.View.Settings.ThemeMode != "dark" {
		t.Fatal("persistent application data lost")
	}
	reply = second.request(t, "GET", "/journal?source=UI", nil)
	var page models.JournalPage
	if err := json.Unmarshal(reply.Body, &page); err != nil || len(page.Entries) != 1 || page.Entries[0].ClientID != "persisted-ui-event" {
		t.Fatal("journal lost across backend restart", err)
	}
}

func TestAPIShutdownDeliversAcknowledgementBeforeClosingTransport(t *testing.T) {
	client := startAPI(t, t.TempDir())
	conn := client.subscribe(t)
	reply := client.request(t, "POST", "/shutdown", nil)
	if reply.Status != 200 || strings.TrimSpace(string(reply.Body)) != "{}" {
		t.Fatal("shutdown acknowledgement lost", reply.Status)
	}
	if _, _, err := conn.Read(client.ctx); err == nil || client.ctx.Err() != nil {
		t.Fatal("shutdown did not close the event stream", err)
	}
	client.stop()
}

func TestExplicitExitAfterHelperLoss(t *testing.T) {
	runner := fakeRunner{started: make(chan struct{}), err: models.NewError("helper_lost", "Tunnel event read failed: EOF")}
	app := newApplication(t, runner, false)
	if app.Execute("import_profile", httpapi.Arguments{Name: "Fixture", Content: fixture(t)}).Status != "ok" {
		t.Fatal("import failed")
	}
	client := serveAPI(t, app)
	id := appView(t, app).Profiles[0].ID
	if app.Execute("connect", httpapi.Arguments{ProfileID: id}).Status != "accepted" {
		t.Fatal("connect failed")
	}
	select {
	case <-runner.started:
	case <-client.ctx.Done():
		t.Fatal("runner did not start")
	}
	// A strict shutdown waits for the runner but must not authorize an update.
	checkLoss := func(path string) {
		t.Helper()
		reply := client.request(t, "POST", path, nil)
		if reply.Status != 500 || strings.TrimSpace(string(reply.Body)) != `{"code":409}` {
			t.Fatalf("expected numeric helper loss for %s: %d %s", path, reply.Status, reply.Body)
		}
	}
	checkLoss("/shutdown")
	conn := client.subscribe(t)
	reply := client.request(t, "POST", "/connect", map[string]string{"profile_id": id})
	if reply.Status != 400 || strings.TrimSpace(string(reply.Body)) != `{"code":251}` {
		t.Fatal("reconnect must remain blocked until exit")
	}
	checkLoss("/shutdown?exit=true")
	for {
		if _, _, err := conn.Read(client.ctx); err != nil {
			if client.ctx.Err() != nil {
				t.Fatal("exit left the backend running")
			}
			break
		}
	}
	requireFailure(t, app.Execute("connect", httpapi.Arguments{ProfileID: id}), "closing")
}

func TestJournalDiagnosticsAreFilteredPagedAndExportedAcrossBackendRuns(t *testing.T) {
	dir := t.TempDir()
	first := startAPI(t, dir)
	if response := first.request(t, "POST", "/connect?private_parameter=hidden", map[string]any{"profile_id": "private-profile"}); response.Status != 400 {
		t.Fatal("test tunnel must stay disconnected", response.Status)
	}
	const diagnostics = "/journal?level=DEBUG&component=HTTP&limit=1"
	readPage := func(client *apiClient, path string) models.JournalPage {
		t.Helper()
		reply := client.request(t, "GET", path, nil)
		var page models.JournalPage
		if err := json.Unmarshal(reply.Body, &page); err != nil || reply.Status != 200 {
			t.Fatalf("journal query failed: HTTP %d: %s (%v)", reply.Status, reply.Body, err)
		}
		return page
	}
	head := readPage(first, diagnostics)
	if len(head.Entries) != 1 || !head.HasMore {
		t.Fatal("newest page did not contain the request outcome", head)
	}
	tail := readPage(first, diagnostics+"&before_id="+strconv.FormatInt(head.NextBeforeID, 10))
	run := head.Entries[0].BackendRunID
	if len(tail.Entries) != 1 || tail.HasMore || run == "" || head.Entries[0].RequestID == "" ||
		tail.Entries[0].RequestID != head.Entries[0].RequestID || tail.Entries[0].BackendRunID != run ||
		tail.Entries[0].ID >= head.Entries[0].ID {
		t.Fatal("request events lost correlation or repeated across pages")
	}
	first.stop()
	second := startAPI(t, dir)
	runs := readPage(second, "/journal?component=BACKEND")
	if len(runs.Entries) != 3 || runs.Entries[0].BackendRunID == run || runs.Entries[1].BackendRunID != run ||
		!strings.Contains(runs.Entries[1].Message, "stopped") {
		t.Fatal("backend runs were not separated across restart", runs)
	}
	current := readPage(second, "/journal?component=BACKEND&period=run")
	if len(current.Entries) != 1 || current.Entries[0].ID != runs.Entries[0].ID {
		t.Fatal("current session included a previous backend run", current)
	}
	missing := filepath.Join(dir, "unavailable-system-temp")
	for _, variable := range []string{"TMPDIR", "TMP", "TEMP"} {
		t.Setenv(variable, missing)
	}
	export := second.request(t, "GET", "/journal/export?level=DEBUG&component=HTTP&backend_run_id="+run+"&limit=1", nil)
	text := string(export.Body)
	if export.Status != 200 || !strings.HasPrefix(text, "Exported at: ") || strings.Count(text, "\n") != 3 || !strings.Contains(text, "[DEBUG] [HTTP ·") ||
		!strings.Contains(text, "POST /connect") || !strings.Contains(text, "code: 249_test_profile") || strings.Contains(text, "private") {
		t.Fatalf("export did not contain all safe matches: HTTP %d: %q", export.Status, text)
	}
	if response := second.request(t, "GET", "/state", nil); response.Status != 200 {
		t.Fatal("state request failed", response.Status)
	}
	state := readPage(second, "/journal?component=HTTP&search="+url.QueryEscape("GET /state"))
	if len(state.Entries) != 2 || !strings.Contains(state.Entries[0].Message, "HTTP 200") ||
		state.Entries[0].RequestID == "" || state.Entries[0].RequestID != state.Entries[1].RequestID {
		t.Fatal("background status request was not traced", state)
	}
}

func TestLocalAPIRequiresAuthenticationForHTTPAndEvents(t *testing.T) {
	client := startAPI(t, t.TempDir())
	for _, path := range []string{"/state", "/events"} {
		for _, scenario := range []string{"missing token", "browser origin", "wrong host"} {
			t.Run(path+"/"+scenario, func(t *testing.T) {
				req, err := http.NewRequestWithContext(client.ctx, http.MethodGet, client.connection.Endpoint+path, nil)
				if err != nil {
					t.Fatal(err)
				}
				if scenario != "missing token" {
					req.Header.Set("Authorization", "Bearer "+client.connection.Token)
				}
				if scenario == "browser origin" {
					req.Header.Set("Origin", client.connection.Endpoint)
				}
				if scenario == "wrong host" {
					req.Host = "localhost"
				}
				response, err := http.DefaultClient.Do(req)
				if err != nil {
					t.Fatal(err)
				}
				response.Body.Close()
				if response.StatusCode != http.StatusForbidden {
					t.Fatalf("got HTTP %d, want 403", response.StatusCode)
				}
			})
		}
	}
}

func TestHTTPRemainsAvailableWithoutEventSubscription(t *testing.T) {
	client := startAPI(t, t.TempDir())
	conn := client.subscribe(t)
	conn.CloseNow()
	saved := client.request(t, "PUT", "/settings", map[string]any{"settings": models.AppSettings{ThemeMode: "dark", UIScale: 1}})
	if saved.Status != http.StatusOK {
		t.Fatal("HTTP write required an active subscription", saved.Status)
	}
	state := client.request(t, "GET", "/state", nil)
	var view httpapi.Snapshot
	if err := json.Unmarshal(state.Body, &view); err != nil || state.Status != http.StatusOK || view.View.Settings.ThemeMode != "dark" {
		t.Fatal("HTTP state was not updated", err)
	}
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

func TestCoalescedEventsKeepLatestStateAndJournalRevision(t *testing.T) {
	barrier := &writeBarrier{entered: make(chan struct{}), release: make(chan struct{})}
	defer barrier.open()
	observer := startAPI(t, t.TempDir(), func(listener net.Listener) net.Listener { return &gatedListener{Listener: listener, barrier: barrier} })
	conn := observer.subscribe(t)
	barrier.enabled.Store(true)
	if observer.request(t, "POST", "/journal/events", map[string]any{"events": []models.ClientEvent{{ID: "before-stall", Code: "app_opened"}}}).Status != 200 {
		t.Fatal("first event rejected")
	}
	select {
	case <-barrier.entered:
	case <-time.After(time.Second):
		t.Fatal("observer network was not stalled")
	}
	if observer.request(t, "POST", "/journal/events", map[string]any{"events": []models.ClientEvent{{ID: "during-stall", Code: "profile_import_opened"}}}).Status != 200 {
		t.Fatal("second event rejected")
	}
	settings := models.AppSettings{ThemeMode: "system", UIScale: 1}
	settings.ThemeMode = "dark"
	if observer.request(t, "PUT", "/settings", map[string]any{"settings": settings}).Status != 200 {
		t.Fatal("settings rejected")
	}
	var expected httpapi.Snapshot
	reply := observer.request(t, "GET", "/state", nil)
	if err := json.Unmarshal(reply.Body, &expected); err != nil || reply.Status != 200 {
		t.Fatal("state unavailable", err)
	}
	barrier.open()
	first := readEvent(t, observer.ctx, conn)
	if _, full := first["view"]; full || !bytes.Contains(first["stats"], []byte("rx_bytes")) {
		t.Fatal("journal-only event was not compact", first)
	}
	for {
		event := readEvent(t, observer.ctx, conn)
		var revision uint64
		if err := json.Unmarshal(event["revision"], &revision); err != nil {
			t.Fatal(err)
		}
		if revision < expected.Revision {
			continue
		}
		var view models.AppView
		if err := json.Unmarshal(event["view"], &view); err != nil || view.Settings.ThemeMode != "dark" ||
			view.JournalRevision < expected.View.JournalRevision || bytes.Contains(event["view"], []byte(`"journal_entries"`)) {
			t.Fatal("coalesced state lost an update or pushed log bodies", err)
		}
		break
	}
	reply = observer.request(t, "GET", "/journal?source=UI", nil)
	var page models.JournalPage
	if err := json.Unmarshal(reply.Body, &page); err != nil || len(page.Entries) != 2 || page.Entries[0].ClientID != "during-stall" {
		t.Fatal("journal update not available over HTTP", err)
	}
}

func (c *apiClient) subscribe(t *testing.T) *ws.Conn {
	t.Helper()
	header := http.Header{"Authorization": []string{"Bearer " + c.connection.Token}}
	endpoint := "ws" + strings.TrimPrefix(c.connection.Endpoint, "http") + "/events"
	conn, _, err := ws.Dial(c.ctx, endpoint, &ws.DialOptions{HTTPHeader: header})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { conn.CloseNow() })
	if readEvent(t, c.ctx, conn)["view"] == nil {
		t.Fatal("subscription did not start with a full view")
	}
	return conn
}

func readEvent(t *testing.T, ctx context.Context, conn *ws.Conn) map[string]json.RawMessage {
	t.Helper()
	_, raw, err := conn.Read(ctx)
	if err != nil {
		t.Fatal(err)
	}
	var event map[string]json.RawMessage
	if err := json.Unmarshal(raw, &event); err != nil {
		t.Fatal(err)
	}
	return event
}

type reply struct {
	Status int
	Body   []byte
}

func (c *apiClient) request(t *testing.T, method, path string, body any) reply {
	t.Helper()
	var content io.Reader
	if body != nil {
		raw, err := json.Marshal(body)
		if err != nil {
			t.Fatal(err)
		}
		content = bytes.NewReader(raw)
	}
	req, err := http.NewRequestWithContext(c.ctx, method, c.connection.Endpoint+path, content)
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("Authorization", "Bearer "+c.connection.Token)
	response, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	raw, err := io.ReadAll(response.Body)
	if err != nil {
		t.Fatal(err)
	}
	return reply{response.StatusCode, raw}
}

func TestAPISeparatesProfilesConnectionJournalAndPreferences(t *testing.T) {
	dir := t.TempDir()
	client := startAPI(t, dir)
	imported := client.request(t, "POST", "/profiles", map[string]any{"name": "Fixture", "content": fixture(t)})
	if imported.Status != 200 {
		t.Fatal("profile import rejected")
	}
	var info struct {
		ID string `json:"profile_id"`
	}
	if err := json.Unmarshal(imported.Body, &info); err != nil || info.ID == "" {
		t.Fatal("missing profile ID")
	}
	reply := client.request(t, "POST", "/connect", map[string]any{"profile_id": info.ID})
	if reply.Status != 400 || strings.TrimSpace(string(reply.Body)) != `{"code":249}` {
		t.Fatal("test API attempted real VPN")
	}
	reply = client.request(t, "POST", "/journal/events", map[string]any{"events": []models.ClientEvent{{ID: "ui-event-1", Code: "app_opened"}}})
	if reply.Status != 200 {
		t.Fatal("UI event rejected")
	}
	reply = client.request(t, "POST", "/journal/events", map[string]any{"events": []models.ClientEvent{{ID: "unsafe", Code: "private-config-do-not-copy"}}})
	if reply.Status != 400 || strings.Contains(string(reply.Body), "private-config") {
		t.Fatal("unsafe event boundary")
	}
	reply = client.request(t, "GET", "/journal?source=UI&limit=1&search="+url.QueryEscape("interface"), nil)
	var page models.JournalPage
	if err := json.Unmarshal(reply.Body, &page); err != nil || reply.Status != 200 || len(page.Entries) != 1 || page.Entries[0].ClientID != "ui-event-1" {
		t.Fatal("journal query failed", err)
	}
	reply = client.request(t, "GET", "/journal?sources=UI%2CSERVICE&levels=INFO%2CWARN&search="+url.QueryEscape("interface"), nil)
	if err := json.Unmarshal(reply.Body, &page); err != nil || reply.Status != 200 || len(page.Entries) != 1 || page.Entries[0].ClientID != "ui-event-1" {
		t.Fatal("multi-select journal query failed", err)
	}
	reply = client.request(t, "GET", "/journal?sources=UI%2CSERVICE&levels=", nil)
	if err := json.Unmarshal(reply.Body, &page); err != nil || reply.Status != 200 || len(page.Entries) != 0 {
		t.Fatal("an empty level selection should match nothing", err)
	}
	settings := models.AppSettings{ThemeMode: "system", UIScale: 1}
	settings.ThemeMode = "dark"
	settings.SelectedProfileID = info.ID
	reply = client.request(t, "PUT", "/settings", map[string]any{"settings": settings})
	if reply.Status != 200 {
		t.Fatal("preferences not saved")
	}
	reply = client.request(t, "GET", "/state", nil)
	var view httpapi.Snapshot
	if err := json.Unmarshal(reply.Body, &view); err != nil {
		t.Fatal(err)
	}
	if len(view.View.Profiles) != 1 || view.View.Settings.ThemeMode != "dark" || view.View.Snapshot.State != models.Disconnected || view.View.JournalRevision == 0 {
		t.Fatal("features not composed into authoritative state")
	}
	if strings.Contains(string(reply.Body), "MLKEM") || strings.Contains(string(reply.Body), "PresharedKey") {
		t.Fatal("state exposed configuration")
	}
	reply = client.request(t, "DELETE", "/profiles/"+info.ID, nil)
	if reply.Status != 200 {
		t.Fatal("profile deletion rejected")
	}
	reply = client.request(t, "DELETE", "/journal", nil)
	if reply.Status != 200 {
		t.Fatal("journal clear rejected")
	}
	reply = client.request(t, "GET", "/journal", nil)
	if err := json.Unmarshal(reply.Body, &page); err != nil || len(page.Entries) != 0 {
		t.Fatal("deleted journal still visible")
	}
}
