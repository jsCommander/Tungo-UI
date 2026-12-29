package journal_test

import (
	"context"
	"errors"
	"fmt"
	"io/fs"
	"log/slog"
	"net"
	"strings"
	"syscall"
	"testing"
	"time"

	"tungo-app/vpn-backend/models"
	journal "tungo-app/vpn-backend/services/journal"
	client "tungo/vpn"
)

func TestCoreJournalPreservesActualRecordsWithoutSensitiveAttributes(t *testing.T) {
	var entries []models.JournalEntry
	logger := slog.New(journal.NewCoreLogHandler(func(entry models.JournalEntry) { entries = append(entries, entry) }))
	logger.Info("starting client", "configuration", "private-config-do-not-copy", "key", "secret-key")
	logger.Warn("VPN session failed", "err", fmt.Errorf("dial wss://example.invalid:443/ws: %w", syscall.ECONNREFUSED))
	logger.Error("keepalive: send ping", "err", errors.New("write tcp: broken pipe"))
	logger.Warn("domain lookup", "err", &net.DNSError{Name: "vpn.example.org", Server: "192.0.2.1:53", Err: "no such host", IsNotFound: true})
	logger.Info("unknown message with private-key-do-not-copy")
	if len(entries) != 4 {
		t.Fatalf("expected the four audited core records, got %d", len(entries))
	}
	if entries[0].Message != "starting client" || entries[0].Level != "info" || entries[1].Level != "warn" || entries[2].Level != "error" {
		t.Fatal("original message or severity lost")
	}
	if !strings.Contains(entries[1].Message, "example.invalid:443/ws: "+syscall.ECONNREFUSED.Error()) ||
		!strings.HasPrefix(entries[2].Message, "keepalive: send ping · error=write tcp: broken pipe\n") ||
		!strings.Contains(entries[3].Message, "lookup vpn.example.org on 192.0.2.1:53: no such host") {
		t.Fatal("network failure details lost")
	}
	if journal.ReportMessage(entries[3]) != entries[3].Message {
		t.Fatal("unrelated DNS resolver or trace was masked")
	}
	for _, entry := range entries {
		if entry.Source != "CORE" || entry.Component == "" {
			t.Fatal("core event lost its origin")
		}
		if _, err := time.Parse(time.RFC3339Nano, entry.Time); err != nil {
			t.Fatal("core event has no parseable UTC timestamp")
		}
		if strings.Contains(entry.Message, "private-config-do-not-copy") || strings.Contains(entry.Message, "secret-key") {
			t.Fatal("sensitive attribute crossed the journal boundary")
		}
	}
	// Capturing attributes must not execute arbitrary String/LogValue methods.
	logger.With("payload", panicLogValue{}).Log(context.Background(), slog.LevelDebug, "starting client")
}

type panicLogValue struct{}

func (panicLogValue) LogValue() slog.Value { panic("sensitive LogValuer was evaluated") }

func TestCoreJournalPreservesOriginalErrors(t *testing.T) {
	for _, err := range []error{
		&fs.PathError{Op: "read", Path: "vpn-tun", Err: fs.ErrClosed},
		&client.ConnectionError{Stage: client.StageWebSocket, Err: errors.New("unexpected HTTP status 502")},
		fmt.Errorf("read tcp 192.0.2.1:1234->192.0.2.2:443: %w", errors.New("peer ended stream")),
		errors.New("server unreachable (no data for 15s)"),
	} {
		var got models.JournalEntry
		logger := slog.New(journal.NewCoreLogHandler(func(entry models.JournalEntry) { got = entry }))
		logger.Error("VPN session failed", "err", err)
		if !strings.HasPrefix(got.Message, "VPN session failed · error="+err.Error()+"\n") || !strings.Contains(got.Message, "core_logs_test.go:") {
			t.Errorf("lost original error: %q", got.Message)
		}
	}
}

func TestNewCoreFailureCapturesCallerBeforeAsyncDelivery(t *testing.T) {
	var got models.JournalEntry
	ctx := journal.WithSessionLogs(context.Background(), func(entry models.JournalEntry) { got = entry })
	stop := journal.CaptureCoreLogs(ctx)
	slog.Warn("new transport failure", "error", fmt.Errorf("read vpn-tun: %w", syscall.EBADF))
	stop()
	if !strings.Contains(got.Message, "new transport failure · error=read vpn-tun: "+syscall.EBADF.Error()) ||
		!strings.Contains(got.Message, "TestNewCoreFailureCapturesCallerBeforeAsyncDelivery") {
		t.Fatalf("missing source trace: %q", got.Message)
	}
}
