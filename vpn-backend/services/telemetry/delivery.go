// Package telemetry delivers a durable, sanitized journal window per incident.
package telemetry

import (
	"bytes"
	"compress/gzip"
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"regexp"
	"runtime"
	"strings"
	"sync"
	"time"

	"tungo-app/internal/errorreport"
	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
	"tungo-app/vpn-backend/utils"
)

const aftermath = 10 * time.Second

type Sender struct {
	db           *database.Database
	logs         *journal.Journal
	version, url string
	notify       func()
	client       *http.Client
	cancel       context.CancelFunc
	workers      sync.WaitGroup
	space        chan struct{}
	interval     time.Duration
}

func New(db *database.Database, logs *journal.Journal, version string, notify func()) *Sender {
	return &Sender{db: db, logs: logs, version: version, notify: notify, interval: time.Minute, url: "https://tungo-ui.ru" + errorreport.Path,
		client: &http.Client{Timeout: 5 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}}
}

// Start and Stop are serialized with settings writes by the application.
func (s *Sender) Start() {
	if s == nil || s.cancel != nil {
		return
	}
	ctx, cancel := context.WithCancel(context.Background())
	s.cancel = cancel
	s.space = make(chan struct{}, 1)
	s.workers.Go(func() { s.prepare(ctx) })
	s.workers.Go(func() {
		for ctx.Err() == nil {
			s.drain(ctx)
			select {
			case <-ctx.Done():
				return
			case <-time.After(s.interval):
			}
		}
	})
}

func (s *Sender) Stop() {
	if s == nil || s.cancel == nil {
		return
	}
	s.cancel()
	s.workers.Wait()
	s.cancel = nil
}

func (s *Sender) record(level, message string) {
	e := journal.NewEntry(level, message)
	e.Component = "TELEMETRY"
	s.logs.Append(e)
	s.notify()
}

func (s *Sender) prepare(ctx context.Context) {
	for ctx.Err() == nil {
		first, err := s.db.NextIncident(ctx)
		if err == nil && first.ID == 0 {
			select {
			case <-ctx.Done():
				return
			case <-s.logs.ErrorsReady():
				continue
			}
		}
		var t time.Time
		if err == nil {
			t, err = time.Parse(time.RFC3339Nano, first.Time)
		}
		if err == nil {
			wait := min(time.Until(t.Add(aftermath)), aftermath)
			if wait > 0 {
				select {
				case <-ctx.Done():
					return
				case <-time.After(wait):
				}
			}
			err = s.collect(ctx, first, t)
			if err == nil {
				continue
			}
		}
		if ctx.Err() != nil {
			return
		}
		if errors.Is(err, database.ErrOutboxFull) {
			s.record("warn", "Report storage full; waiting for delivery")
			select {
			case <-ctx.Done():
				return
			case <-s.space:
				continue
			}
		}
		s.record("warn", "Report preparation deferred")
		select {
		case <-ctx.Done():
			return
		case <-time.After(s.interval):
		}
	}
}

// Only the timer and startup initiate network activity. Never hold a SQLite
// transaction while waiting for the collector.
func (s *Sender) drain(ctx context.Context) {
	for ctx.Err() == nil {
		packet, err := s.db.NextDelivery(ctx)
		if err != nil {
			if ctx.Err() == nil {
				s.record("warn", "Could not read report queue")
			}
			return
		}
		if packet.ReportID == "" {
			return
		}
		status, err := s.send(ctx, packet)
		if ctx.Err() != nil {
			return
		}
		if err == nil && status == http.StatusNoContent {
			select {
			case s.space <- struct{}{}:
			default:
			}
			s.record("info", fmt.Sprintf("Report delivered: %.8s · HTTP 204", packet.ReportID))
			continue
		}
		if err == nil && (status == 400 || status == 413) {
			if s.db.RejectDelivery(ctx, packet.ReportID, status) == nil {
				s.record("warn", fmt.Sprintf("Report rejected: %.8s · HTTP %d", packet.ReportID, status))
				continue
			}
		}
		s.record("warn", "Delivery deferred until the next scheduled check")
		return
	}
}

func (s *Sender) send(ctx context.Context, state database.Delivery) (int, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, s.url, bytes.NewReader(state.Payload))
	if err != nil {
		return 0, err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Content-Encoding", "gzip")
	resp, err := s.client.Do(req)
	if err != nil {
		return 0, err
	}
	resp.Body.Close()
	if resp.StatusCode == 204 {
		return 204, s.db.ConfirmDelivery(ctx, state.ReportID)
	}
	return resp.StatusCode, nil
}

var runID = regexp.MustCompile(`^[A-Z2-7]{26}@(development|[0-9]+\.[0-9]+\.[0-9]+)$`)
var sessionID = regexp.MustCompile(`^[a-f0-9]{32}$`)
var requestID = regexp.MustCompile(`^[0-9]{1,20}$`)
var component = regexp.MustCompile(`^[A-Za-z0-9_-]{1,64}$`)
var uiVersion = regexp.MustCompile(`^\d{1,9}\.\d{1,9}\.\d{1,9}$`)

type line struct {
	id    int64
	entry errorreport.Entry
}

func (s *Sender) collect(ctx context.Context, first database.Incident, t time.Time) error {
	var uuid [16]byte
	rand.Read(uuid[:])
	uuid[6] = uuid[6]&15 | 64
	uuid[8] = uuid[8]&63 | 128
	report := errorreport.Report{ID: fmt.Sprintf("%x-%x-%x-%x-%x", uuid[:4], uuid[4:6], uuid[6:8], uuid[8:10], uuid[10:]), Incident: t, Version: s.version, OS: runtime.GOOS, Arch: runtime.GOARCH}
	report.OSVersion, report.Model = deviceInfo()
	if version := s.db.InterfaceVersion(ctx, first.Time); uiVersion.MatchString(version) {
		report.AppVersion = version
	}
	if _, version, ok := strings.Cut(first.BackendRunID, "@"); ok && runID.MatchString(first.BackendRunID) {
		report.Version = version
	}
	profiles := map[string]int{}
	var lines []line
	pivot := -1
	// SQLite julianday rounds to milliseconds. Recheck exact bounds below.
	start, end := t.Add(-time.Hour), t.Add(aftermath)
	// A crash imported on startup can predate the local collection boundary.
	if since, err := time.Parse(time.RFC3339Nano, first.StartTime); err == nil && since.After(start) && !since.After(t) {
		start = since.Truncate(time.Millisecond)
	}
	q := models.JournalQuery{From: utils.UTCTimestamp(start.Add(-time.Millisecond)), Until: utils.UTCTimestamp(end.Add(time.Millisecond))}
	err := s.db.WalkJournal(ctx, q, func(e models.JournalEntry) error {
		if e.ID <= first.StartID || !journal.IncludeInReport(e) {
			return nil
		}
		at, err := time.Parse(time.RFC3339Nano, e.Time)
		if err != nil || at.Before(start) || at.After(end) {
			return nil
		}
		if len(lines) >= errorreport.MaxEntries {
			report.Truncated = true
			if pivot >= 0 {
				return nil
			}
			lines = lines[len(lines)/2:]
		}
		l := errorreport.Entry{Time: e.Time, Source: e.Source, Level: e.Level, Component: e.Component, Message: journal.ReportMessage(e)}
		switch l.Source {
		case "UI", "SERVICE", "CORE", "IPC":
		default:
			l.Source = "OTHER"
		}
		if !component.MatchString(l.Component) {
			l.Component = ""
		}
		if runID.MatchString(e.BackendRunID) {
			l.Run = e.BackendRunID
		}
		if sessionID.MatchString(e.SessionID) {
			l.Session = e.SessionID
		}
		if requestID.MatchString(e.RequestID) {
			l.Request = e.RequestID
		}
		if e.ProfileName != "" {
			if profiles[e.ProfileName] == 0 {
				profiles[e.ProfileName] = len(profiles) + 1
			}
			l.Profile = profiles[e.ProfileName]
		}
		if e.ID == first.ID {
			pivot = len(lines)
		}
		lines = append(lines, line{e.ID, l})
		return nil
	})
	if err != nil {
		return err
	}
	if pivot < 0 {
		return errors.New("incident missing from journal")
	}
	for {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		report.Logs = make([]errorreport.Entry, len(lines))
		var ids []int64
		for i, row := range lines {
			report.Logs[i] = row.entry
			if row.entry.Level == "error" && row.id >= first.ID {
				ids = append(ids, row.id)
			}
		}
		raw, err := json.Marshal(report)
		if err != nil {
			return err
		}
		var buf bytes.Buffer
		z := gzip.NewWriter(&buf)
		if _, err = z.Write(raw); err != nil {
			return err
		}
		if err = z.Close(); err != nil {
			return err
		}
		if len(raw) <= errorreport.MaxJSON && buf.Len() <= errorreport.MaxCompressed {
			if !report.Valid() {
				return errors.New("invalid report")
			}
			packet := database.Delivery{ReportID: report.ID, Payload: buf.Bytes()}
			if err := s.db.QueueDelivery(ctx, first.ID, packet, ids); err != nil {
				return err
			}
			s.record("info", "Report queued: "+report.ID[:8])
			return nil
		}
		if len(lines) == 1 {
			return errors.New("oversized incident")
		}
		report.Truncated = true
		mid := len(lines) / 2
		if pivot >= mid {
			lines = lines[mid:]
			pivot -= mid
		} else {
			lines = lines[:mid]
		}
	}
}
