package journal

import (
	"context"
	"crypto/x509"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"tungo-app/vpn-backend/models"
	client "tungo/vpn"
)

type sessionLogKey struct{}

// SilenceCoreLogs discards unfiltered core output outside a captured session.
func SilenceCoreLogs() {
	slog.SetDefault(slog.New(slog.NewTextHandler(io.Discard, nil)))
}

func WithSessionLogs(ctx context.Context, emit func(models.JournalEntry)) context.Context {
	return context.WithValue(ctx, sessionLogKey{}, emit)
}

func ForwardSessionLog(ctx context.Context, entry models.JournalEntry) {
	if emit, ok := ctx.Value(sessionLogKey{}).(func(models.JournalEntry)); ok {
		emit(entry)
	}
}

// Core uses slog's process-wide logger. GUI processes run at most one network
// session; capture is scoped to that session, not to an arbitrary UI lifetime.
var coreLogCapture sync.Mutex

func CaptureCoreLogs(ctx context.Context) func() {
	coreLogCapture.Lock()
	previous := slog.Default()
	queue := make(chan models.JournalEntry, 128)
	var dropped atomic.Uint64
	var finished sync.WaitGroup
	finished.Add(1)
	go func() {
		defer finished.Done()
		for entry := range queue {
			ForwardSessionLog(ctx, entry)
		}
	}()
	var gate sync.Mutex
	closed := false
	var second int64
	var count int
	slog.SetDefault(slog.New(NewCoreLogHandler(func(entry models.JournalEntry) {
		gate.Lock()
		defer gate.Unlock()
		if closed {
			return
		}
		if now := time.Now().Unix(); now != second {
			second, count = now, 0
		}
		if count >= 30 {
			dropped.Add(1)
			return
		}
		count++
		select {
		case queue <- entry:
		default:
			dropped.Add(1)
		}
	})))
	var once sync.Once
	return func() {
		once.Do(func() {
			slog.SetDefault(previous)
			gate.Lock()
			closed = true
			close(queue)
			gate.Unlock()
			finished.Wait()
			if count := dropped.Load(); count != 0 {
				entry := NewEntry("warn", fmt.Sprintf("Dropped %d core log entries due to rate or queue limits", count))
				entry.Component = "LOGGER"
				ForwardSessionLog(ctx, entry)
			}
			coreLogCapture.Unlock()
		})
	}
}

// NewCoreLogHandler forwards real core records, not reconstructed state messages.
// Only audited literal messages cross the GUI boundary. Arbitrary attributes,
// error strings, URLs, configuration names and LogValuers are never serialized.
func NewCoreLogHandler(emit func(models.JournalEntry)) slog.Handler {
	return &coreLogHandler{emit: emit}
}

type coreLogHandler struct {
	emit  func(models.JournalEntry)
	attrs []slog.Attr
	group string
}

func (h *coreLogHandler) Enabled(context.Context, slog.Level) bool { return true }

func (h *coreLogHandler) Handle(_ context.Context, record slog.Record) error {
	component, ok := coreMessages[record.Message]
	if !ok {
		return nil
	}
	entry := NewEntry(strings.ToLower(record.Level.String()), record.Message)
	entry.Source, entry.Component = "CORE", component
	if !record.Time.IsZero() {
		entry.Time = record.Time.UTC().Format("2006-01-02T15:04:05.000Z")
	}
	add := func(attr slog.Attr) {
		if h.group != "" {
			return
		}
		if attr.Key == "err" && attr.Value.Kind() == slog.KindAny {
			if err, ok := attr.Value.Any().(error); ok && err != nil {
				entry.Message += " · error=" + ErrorKind(err)
			}
		}
	}
	for _, attr := range h.attrs {
		add(attr)
	}
	record.Attrs(func(attr slog.Attr) bool { add(attr); return true })
	h.emit(entry)
	return nil
}

func (h *coreLogHandler) WithAttrs(attrs []slog.Attr) slog.Handler {
	copy := *h
	copy.attrs = append(append([]slog.Attr{}, h.attrs...), attrs...)
	return &copy
}

func (h *coreLogHandler) WithGroup(name string) slog.Handler {
	copy := *h
	copy.group += name
	return &copy
}

// ErrorKind describes a failure without including arbitrary error text.
func ErrorKind(err error) string {
	var connection *client.ConnectionError
	if errors.As(err, &connection) {
		return connection.Stage.String() + ": " + ErrorKind(connection.Err)
	}
	var resume *client.ResumeDetectedError
	if errors.As(err, &resume) {
		if resume.ExpectedTick > 0 {
			return fmt.Sprintf("system resume inferred from a timer delay · monotonic_elapsed_ms=%d · expected_tick_ms=%d · resume_gap_ms=%d",
				resume.MonotonicElapsed.Milliseconds(), resume.ExpectedTick.Milliseconds(), resume.Gap.Milliseconds())
		}
		return fmt.Sprintf("system resume inferred from a clock gap · wall_elapsed_ms=%d · monotonic_elapsed_ms=%d · resume_gap_ms=%d",
			resume.WallElapsed.Milliseconds(), resume.MonotonicElapsed.Milliseconds(), resume.Gap.Milliseconds())
	}
	var platform *models.AppError
	if errors.As(err, &platform) {
		// Do not serialize arbitrary error codes or messages, even from this type.
		switch platform.Code {
		case "permission":
			return "Android VPN permission denied or revoked"
		case "tun_configuration":
			return "Android TUN configuration rejected"
		case "tun_setup":
			return "Android TUN creation failed"
		}
	}
	for _, known := range []struct {
		err  error
		name string
	}{
		{context.Canceled, "cancelled"}, {context.DeadlineExceeded, "timeout"},
		{syscall.ECONNREFUSED, "connection refused"}, {syscall.ECONNRESET, "connection reset"},
		{syscall.EPIPE, "broken pipe"},
		{syscall.ENETUNREACH, "network unreachable"}, {syscall.EHOSTUNREACH, "host unreachable"},
		{syscall.EACCES, "permission denied"}, {syscall.EPERM, "operation not permitted"},
		{io.EOF, "EOF"}, {io.ErrUnexpectedEOF, "unexpected EOF"}, {net.ErrClosed, "connection closed"},
		{client.ErrNoFailoverCandidates, "no failover candidate"},
	} {
		if errors.Is(err, known.err) {
			return known.name
		}
	}
	var dns *net.DNSError
	if errors.As(err, &dns) {
		switch {
		case dns.IsTimeout:
			return "DNS timeout"
		case dns.IsNotFound:
			return "DNS name not found"
		default:
			return "DNS lookup failed"
		}
	}
	var certificate x509.CertificateInvalidError
	var authority x509.UnknownAuthorityError
	var hostname x509.HostnameError
	if errors.As(err, &certificate) || errors.As(err, &authority) || errors.As(err, &hostname) {
		return "TLS certificate verification failed"
	}
	var network net.Error
	if errors.As(err, &network) && network.Timeout() {
		return "network timeout"
	}
	// Keep recognizing legacy session errors using complete literals.
	switch err.Error() {
	case "resume detected":
		return "system resume inferred from a clock gap"
	case "server unreachable (no data for 15s)":
		return "UDP liveness timeout: no authenticated packets from the server for 15s"
	}
	// The concrete error type is useful for diagnosis but contains no payload.
	return fmt.Sprintf("%T (details redacted)", err)
}

var coreMessages = map[string]string{
	"starting client":                                           "CLIENT",
	"session error, reconnecting":                               "CLIENT",
	"failover failed":                                           "CLIENT",
	"failover activated":                                        "CLIENT",
	"failed to clean stale tunnel state":                        "TUN",
	"tunneling traffic via TUN device":                          "TUN",
	"domain lookup":                                             "DNS",
	"stale dns cleanup failed":                                  "DNS",
	"failed to configure default route watcher":                 "ROUTES",
	"failed to configure DNS":                                   "DNS",
	"default route watcher failed":                              "ROUTES",
	"default route change detected":                             "ROUTES",
	"discarding invalid DNS backup":                             "DNS",
	"failed to remove restored DNS backup":                      "DNS",
	"client DNSv4 defaults applied":                             "CONFIG",
	"client DNSv6 defaults applied":                             "CONFIG",
	"client tunnel routes replaced with full tunnel: /0 prefix": "CONFIG",
	"client tunnel route host bits cleared":                     "CONFIG",
	"client DNS resolver route added":                           "CONFIG",
	"client MTU was changed to a supported default":             "CONFIG",
	"client dial timeout was changed to a positive default":     "CONFIG",
	"failed to read from TUN":                                   "TUN",
	"write to TCP failed":                                       "TRANSPORT",
	"failed to prepare rekey init":                              "CRYPTO",
	"failed to send rekey init":                                 "CRYPTO",
	"transient write error, packet dropped":                     "TRANSPORT",
	"received EpochExhausted from server, initiating reconnect": "CRYPTO",
	"rekey ack install/apply failed":                            "CRYPTO",
	"read from TCP failed":                                      "TRANSPORT",
	"failed to decrypt data":                                    "CRYPTO",
	"failed to write to TUN":                                    "TUN",
	"keepalive failed to encode ping":                           "TRANSPORT",
	"keepalive failed to send ping":                             "TRANSPORT",
}
