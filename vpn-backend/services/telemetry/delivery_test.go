package telemetry

import (
	"bytes"
	"compress/gzip"
	"context"
	"crypto/tls"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"

	"tungo-app/internal/errorreport"
	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
	"tungo-app/vpn-backend/utils"
)

func openDB(t *testing.T, dir string) *database.Database {
	t.Helper()
	db, err := database.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	return db
}

func toggle(t *testing.T, db *database.Database, enabled bool) {
	t.Helper()
	prefs, _, err := db.Settings(models.AppSettings{ThemeMode: "system", UIScale: 1})
	if err != nil {
		t.Fatal(err)
	}
	prefs.ErrorTelemetryEnabled = &enabled
	if _, err = db.SaveSettings(prefs); err != nil {
		t.Fatal(err)
	}
}

func TestDeliveryReasonsDoNotExposeRequestDetails(t *testing.T) {
	for _, tc := range []struct {
		err  error
		want string
	}{
		{&net.DNSError{Name: "private.invalid", Server: "192.0.2.1"}, "DNS lookup failed"},
		{&net.DNSError{IsTimeout: true}, "DNS timeout"},
		{&tls.CertificateVerificationError{}, "TLS certificate verification failed"},
		{context.DeadlineExceeded, "request timeout"},
		{io.EOF, "connection closed before response"},
	} {
		err := &url.Error{Op: "Post", URL: "https://private.invalid/?key=secret", Err: tc.err}
		if got := deliveryReason(0, err); got != tc.want {
			t.Fatalf("reason %q, want %q", got, tc.want)
		}
	}
}

func TestWindowSurvivesRestartAndLostResponse(t *testing.T) {
	ctx := t.Context()
	dir := t.TempDir()
	db := openDB(t, dir)
	logs, err := journal.New(db, "0.4.11")
	if err != nil {
		t.Fatal(err)
	}
	toggle(t, db, true)
	incident := time.Now().Add(65 * time.Minute)
	add := func(offset time.Duration, level, message string) {
		entry := journal.NewEntry(level, message)
		entry.Time = utils.UTCTimestamp(incident.Add(offset))
		entry.ProfileName = "udp://private.invalid:443"
		logs.Append(entry)
	}
	add(-61*time.Minute, "info", "Profile deleted")
	add(-time.Hour, "info", "Profile added")
	logs.SetVPNServer("sensitive.invalid", "203.0.113.42", "2001:db8::42")
	add(-time.Second, "warn", "udp://private.invalid:443 · 203.0.113.42 · 2001:db8::42")
	if first, err := db.NextIncident(ctx); err != nil || first.ID != 0 {
		t.Fatal("Warnings or old errors started delivery", err)
	}
	add(0, "error", "dial sensitive.invalid failed · code: 501_connection_timeout · restarting tunnel")
	logs.SetVPNServer()
	second := journal.NewEntry("error", "Request completed: GET /state · HTTP 500 · 2 ms")
	second.Time = utils.UTCTimestamp(incident.Add(10 * time.Second))
	second.Component = "HTTP"
	logs.RecordDiagnostics(second)
	add(11*time.Second, "error", "Could not save VPN session result")
	first, err := db.NextIncident(ctx)
	if err != nil || first.ID == 0 {
		t.Fatal("No incident", err)
	}
	s := New(db, logs, "0.4.11", func() {})
	if err = s.collect(ctx, first, incident); err != nil {
		t.Fatal(err)
	}
	state, err := db.NextDelivery(ctx)
	if err != nil || state.ReportID == "" {
		t.Fatal("Report missing", err)
	}
	var sent []byte
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Content-Encoding") != "gzip" || r.Method != "POST" {
			t.Error("wrong wire format")
		}
		body, _ := io.ReadAll(r.Body)
		if sent == nil {
			sent = body
			w.WriteHeader(503)
			return
		}
		if !bytes.Equal(sent, body) {
			t.Error("Different retry payload")
		}
		w.WriteHeader(204)
	}))
	defer server.Close()
	s.url = server.URL
	if status, _ := s.send(ctx, state); status != 503 {
		t.Fatal(status)
	}
	db.Close()
	db = openDB(t, dir)
	defer db.Close()
	s.db = db
	retried, err := db.NextDelivery(ctx)
	if err != nil || retried.ReportID != state.ReportID {
		t.Fatal("Lost pending report", err)
	}
	if status, err := s.send(ctx, retried); err != nil || status != 204 {
		t.Fatal(status, err)
	}
	z, err := gzip.NewReader(bytes.NewReader(sent))
	if err != nil {
		t.Fatal(err)
	}
	defer z.Close()
	raw, err := io.ReadAll(z)
	if err != nil {
		t.Fatal(err)
	}
	for _, secret := range []string{"private", "sensitive", "203.0.113.42", "2001:db8::42", "Profile deleted", "Could not save VPN session result"} {
		if strings.Contains(string(raw), secret) {
			t.Fatal("Excluded data in report", secret)
		}
	}
	var report errorreport.Report
	if err = json.Unmarshal(raw, &report); err != nil || len(report.Logs) != 4 || report.Logs[0].Message != "Profile added" || report.Logs[2].Message != "dial [vpn-server] failed · code: 501_connection_timeout · restarting tunnel" || report.Logs[2].Run == "" || report.Logs[0].Profile != 1 {
		t.Fatal("Wrong journal window", string(raw), err)
	}
	delivered, err := db.NextDelivery(ctx)
	if err != nil || delivered.ReportID != "" {
		t.Fatal("Acknowledged packet still queued", err)
	}
	next, err := db.NextIncident(ctx)
	if err != nil || next.Time != utils.UTCTimestamp(incident.Add(11*time.Second)) {
		t.Fatal("Incorrect remaining job", err)
	}
}

func TestLateCrashAndRepeatedError(t *testing.T) {
	db := openDB(t, t.TempDir())
	defer db.Close()
	logs, err := journal.New(db, "0.4.11")
	if err != nil {
		t.Fatal(err)
	}
	toggle(t, db, true)
	ctx := t.Context()
	stamp := utils.UTCTimestamp(time.Now())
	event := models.ClientEvent{ID: "ui-crash-1", Code: "engine_crash", Detail: stamp}
	for range 2 {
		if err := logs.RecordClientEvent(event); err != nil {
			t.Fatal(err)
		}
	}
	first, err := db.NextIncident(ctx)
	if err != nil || first.Time != stamp {
		t.Fatal("Missing desktop crash", err)
	}
	s := New(db, logs, "0.4.11", func() {})
	at, _ := time.Parse(time.RFC3339Nano, stamp)
	for _, delta := range []time.Duration{11 * time.Second, 2 * time.Second} {
		e := journal.NewEntry("error", "same failure")
		e.Time = utils.UTCTimestamp(at.Add(delta))
		e.Source = "IPC"
		logs.Append(e)
	}
	if err := s.collect(ctx, first, at); err != nil {
		t.Fatal(err)
	}
	state, err := db.NextDelivery(ctx)
	if err != nil || state.ReportID == "" {
		t.Fatal("Skipped out-of-window error or repeated crash", err)
	}
	if err := db.ConfirmDelivery(ctx, state.ReportID); err != nil {
		t.Fatal(err)
	}
	next, err := db.NextIncident(ctx)
	if err != nil || next.Time != utils.UTCTimestamp(at.Add(11*time.Second)) {
		t.Fatal("Missing later occurrence", err)
	}
}

func TestDisablePreservesReportsAndClearDiscardsThem(t *testing.T) {
	db := openDB(t, t.TempDir())
	defer db.Close()
	toggle(t, db, true)
	entry, err := db.AppendJournalEntry(journal.NewEntry("error", "test"))
	if err != nil {
		t.Fatal(err)
	}
	state := database.Delivery{ReportID: "pending-report", Payload: []byte("fixture")}
	if err = db.QueueDelivery(t.Context(), entry.ID, state, []int64{entry.ID}); err != nil {
		t.Fatal(err)
	}
	stale, err := db.AppendJournalEntry(journal.NewEntry("error", "pending"))
	if err != nil {
		t.Fatal(err)
	}
	toggle(t, db, false)
	if packet, err := db.NextDelivery(t.Context()); err != nil || packet.ReportID != "" {
		t.Fatal("Delivery allowed after opt-out", err)
	}
	toggle(t, db, true)
	if packet, err := db.NextDelivery(t.Context()); err != nil || packet.ReportID != state.ReportID {
		t.Fatal("Lost pending report", err)
	}
	if err = db.ClearJournal(); err != nil {
		t.Fatal(err)
	}
	if err = db.QueueDelivery(t.Context(), stale.ID, state, nil); err == nil {
		t.Fatal("Stale builder recreated a packet")
	}
	first, err := db.NextIncident(t.Context())
	if err != nil || first.ID != 0 {
		t.Fatal("Stale job after reset", err)
	}
	state, err = db.NextDelivery(t.Context())
	if err != nil || len(state.Payload) != 0 || state.ReportID != "" {
		t.Fatal("Stale delivery after reset", err)
	}
}

func TestLocalReportsWaitForOptIn(t *testing.T) {
	dir := t.TempDir()
	db := openDB(t, dir)
	logs, err := journal.New(db, "development")
	if err != nil {
		t.Fatal(err)
	}
	ready := make(chan struct{}, 4)
	s := New(db, logs, "development", func() { ready <- struct{}{} })
	uploads := make(chan struct{}, 4)
	s.client.Transport = transportFunc(func(*http.Request) (*http.Response, error) {
		uploads <- struct{}{}
		return &http.Response{StatusCode: 204, Body: http.NoBody}, nil
	})
	for range 2 {
		entry := journal.NewEntry("error", "VPN session failed")
		entry.Time = utils.UTCTimestamp(time.Now().Add(-time.Minute))
		logs.Append(entry)
	}
	s.Start()
	select {
	case <-ready:
	case <-time.After(3 * time.Second):
		s.Stop()
		t.Fatal("Local report was not prepared")
	}
	s.Stop()
	s.drain(t.Context())
	if counts := db.ReportCounts(); counts.Pending != 1 || counts.Delivered != 0 || len(uploads) != 0 {
		t.Fatal("Expected one grouped local report and no upload", counts)
	}
	toggle(t, db, true)
	s.Start()
	select {
	case <-ready:
	case <-time.After(3 * time.Second):
		s.Stop()
		t.Fatal("No immediate delivery on opt-in")
	}
	s.Stop()
	toggle(t, db, false)
	db.Close()
	db = openDB(t, dir)
	defer db.Close()
	if counts := db.ReportCounts(); counts.Pending != 0 || counts.Delivered != 1 || len(uploads) != 1 {
		t.Fatal("Delivery counters did not survive restart", counts)
	}
}

func TestErrorWakesSenderAndShutdownCancelsUpload(t *testing.T) {
	db := openDB(t, t.TempDir())
	defer db.Close()
	toggle(t, db, true)
	logs, err := journal.New(db, "0.4.11")
	if err != nil {
		t.Fatal(err)
	}
	started := make(chan struct{})
	s := New(db, logs, "0.4.11", func() {})
	s.interval = 100 * time.Millisecond
	s.client.Transport = transportFunc(func(r *http.Request) (*http.Response, error) {
		close(started)
		<-r.Context().Done()
		return nil, context.Canceled
	})
	s.Start()
	defer s.Stop()
	logs.RecordDiagnostics(journal.NewEntry("warn", "fixture"))
	since := time.Now()
	logs.RecordDiagnostics(journal.NewEntry("error", "fixture"))
	select {
	case <-started:
		if time.Since(since) < aftermath-time.Millisecond {
			t.Fatal("Did not wait for consequences")
		}
	case <-time.After(15 * time.Second):
		t.Fatal("No upload")
	}
	s.Stop()
	state, err := db.NextDelivery(t.Context())
	if err != nil || state.ReportID == "" {
		t.Fatal("Cancelled request was acknowledged", err)
	}
}

type transportFunc func(*http.Request) (*http.Response, error)

func (fn transportFunc) RoundTrip(r *http.Request) (*http.Response, error) { return fn(r) }

func TestBlockedUploadDoesNotStopPreparation(t *testing.T) {
	t.Parallel()
	db := openDB(t, t.TempDir())
	defer db.Close()
	toggle(t, db, true)
	logs, err := journal.New(db, "development")
	if err != nil {
		t.Fatal(err)
	}
	e, err := db.AppendJournalEntry(journal.NewEntry("error", "first"))
	if err != nil {
		t.Fatal(err)
	}
	if err := db.QueueDelivery(t.Context(), e.ID, database.Delivery{ReportID: "first", Payload: []byte("fixture")}, nil); err != nil {
		t.Fatal(err)
	}
	started := make(chan struct{})
	prepared := make(chan struct{}, 1)
	s := New(db, logs, "development", func() { prepared <- struct{}{} })
	s.client.Timeout = 30 * time.Second
	s.client.Transport = transportFunc(func(r *http.Request) (*http.Response, error) {
		close(started)
		<-r.Context().Done()
		return nil, context.Canceled
	})
	s.Start()
	defer s.Stop()
	select {
	case <-started:
	case <-time.After(5 * time.Second):
		t.Fatal("Startup did not start delivery")
	}
	logs.Append(journal.NewEntry("error", "another incident"))
	select {
	case <-prepared:
	case <-time.After(15 * time.Second):
		t.Fatal("Network blocked report preparation")
	}
	s.Stop()
	if err := db.ConfirmDelivery(t.Context(), "first"); err != nil {
		t.Fatal(err)
	}
	if packet, err := db.NextDelivery(t.Context()); err != nil || packet.ReportID == "" {
		t.Fatal("Second packet missing", err)
	}
}

func TestOfflineQueueRestartsAndSkipsRejectedPacket(t *testing.T) {
	ctx := t.Context()
	dir := t.TempDir()
	db := openDB(t, dir)
	toggle(t, db, true)
	logs, err := journal.New(db, "development")
	if err != nil {
		t.Fatal(err)
	}
	base := time.Now().Add(time.Second)
	for i := range 3 {
		e := journal.NewEntry("error", "same failure")
		e.Time = utils.UTCTimestamp(base.Add(time.Duration(i) * 5 * time.Minute))
		logs.Append(e)
	}
	// Simulate a restart before the collection window closes.
	db.Close()
	db = openDB(t, dir)
	defer db.Close()
	logs, err = journal.New(db, "development")
	if err != nil {
		t.Fatal(err)
	}
	s := New(db, logs, "development", func() {})
	var attempts []time.Time
	var original []byte
	s.client.Transport = transportFunc(func(r *http.Request) (*http.Response, error) {
		payload, err := io.ReadAll(r.Body)
		if err != nil {
			t.Fatal(err)
		}
		if len(attempts) == 0 {
			original = payload
		}
		if len(attempts) < 3 && !bytes.Equal(original, payload) {
			t.Fatal("Retry changed original report")
		}
		z, err := gzip.NewReader(bytes.NewReader(payload))
		if err != nil {
			t.Fatal(err)
		}
		defer z.Close()
		var report errorreport.Report
		if err := json.NewDecoder(z).Decode(&report); err != nil {
			t.Fatal(err)
		}
		attempts = append(attempts, report.Incident)
		status := []int{503, 429, 204, 400, 204}[len(attempts)-1]
		return &http.Response{StatusCode: status, Body: http.NoBody}, nil
	})
	for i := range 3 {
		first, err := db.NextIncident(ctx)
		if err != nil || first.ID == 0 {
			t.Fatal("Missing pending job", err)
		}
		if err := s.collect(ctx, first, base.Add(time.Duration(i)*5*time.Minute)); err != nil {
			t.Fatal(err)
		}
		if i == 0 {
			s.drain(ctx)
		}
	}
	s.drain(ctx)
	if len(attempts) != 2 {
		t.Fatal("Temporary failure did not pause the pass")
	}
	warnings, err := logs.Query(models.JournalQuery{Component: "TELEMETRY", Level: "warn"})
	if err != nil || len(warnings.Entries) != 2 ||
		!strings.Contains(warnings.Entries[0].Message, "reason=HTTP 429 · elapsed_ms=") ||
		!strings.Contains(warnings.Entries[1].Message, "reason=HTTP 503 · elapsed_ms=") {
		t.Fatal("missing HTTP status or duration in delivery warnings", err)
	}
	s.drain(ctx)
	s.drain(ctx)
	if len(attempts) != 5 {
		t.Fatal("Queue blocked or resent a rejected packet", attempts)
	}
	for i, offset := range []int{0, 0, 0, 5, 10} {
		if !attempts[i].Equal(base.Add(time.Duration(offset) * time.Minute)) {
			t.Fatal("Wrong delivery order", attempts)
		}
	}
}

func TestCompactHourLeavesManualExportIntact(t *testing.T) {
	ctx := t.Context()
	db := openDB(t, t.TempDir())
	defer db.Close()
	toggle(t, db, true)
	logs, err := journal.New(db, "0.4.11")
	if err != nil {
		t.Fatal(err)
	}
	start := time.Now().Add(time.Second)
	at := start.Add(time.Hour)
	var events []models.JournalEntry
	add := func(level, component, message string, when time.Time) {
		events = append(events, models.JournalEntry{Source: "SERVICE", Level: level, Component: component, Message: message, Time: utils.UTCTimestamp(when)})
	}
	for i := range 3600 {
		when := start.Add(time.Duration(i) * time.Second)
		add("debug", "STATS", fmt.Sprintf("VPN stats: RX %d B (10 B/s), TX %d B (2 B/s), elapsed %d.0 s", 10*i, 2*i, i), when)
		if i%30 == 0 {
			add("debug", "HTTP", "Request received: GET /state", when)
			add("debug", "HTTP", "Request completed: GET /state · HTTP 200 · 1 ms", when)
		}
	}
	add("info", "HTTP", "VPN state received via GET /state", at)
	add("debug", "DIAGNOSTICS", "YouTube: Resolving DNS", at)
	add("warn", "TELEMETRY", "Delivery deferred", at)
	add("debug", "STATUS", "VPN state: connecting → connected", at)
	add("debug", "HTTP", "Request completed: POST /connect · HTTP 409 · 2 ms", at)
	add("info", "DIAGNOSTICS", "YouTube: Result: ok; received 64 bytes, expected 64 bytes; 43ms", at)
	add("warn", "VPN", "Previous VPN session was interrupted", at)
	add("error", "UNKNOWN", "new failure on 192.0.2.1", at)
	add("error", "HTTP", "Request completed: GET /state · HTTP 500 · 1 ms", at.Add(time.Second))
	for len(events) > 0 {
		n := min(100, len(events))
		logs.RecordDiagnostics(events[:n]...)
		events = events[n:]
	}
	s := New(db, logs, "0.4.11", func() {})
	first, err := db.NextIncident(ctx)
	if err != nil {
		t.Fatal(err)
	}
	if err := s.collect(ctx, first, at); err != nil {
		t.Fatal(err)
	}
	if next, err := db.NextIncident(ctx); err != nil || next.ID != 0 {
		t.Fatal("Errors in the window were not grouped", err)
	}
	packet, err := db.NextDelivery(ctx)
	if err != nil {
		t.Fatal(err)
	}
	z, err := gzip.NewReader(bytes.NewReader(packet.Payload))
	if err != nil {
		t.Fatal(err)
	}
	defer z.Close()
	var report errorreport.Report
	if err := json.NewDecoder(z).Decode(&report); err != nil {
		t.Fatal(err)
	}
	if len(report.Logs) != 6 || report.Truncated {
		t.Fatal("Unexpected context", len(report.Logs))
	}
	for i, want := range []string{"VPN state:", "HTTP 409", "Result: ok", "Previous VPN", "new failure on 192.0.2.1", "HTTP 500"} {
		if !strings.Contains(report.Logs[i].Message, want) {
			t.Fatalf("Missing %s", want)
		}
	}
	var export bytes.Buffer
	if err := logs.ExportPeriod(ctx, "all", &export); err != nil {
		t.Fatal(err)
	}
	if bytes.Count(export.Bytes(), []byte("VPN stats:")) != 3600 || bytes.Count(export.Bytes(), []byte("HTTP 200")) != 120 {
		t.Fatal("Manual export filtered")
	}
	t.Logf("Synthetic hour: %d bytes in manual export; %d events, %d gzip bytes in report", export.Len(), len(report.Logs), len(packet.Payload))
}
