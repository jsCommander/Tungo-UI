package journal

import (
	"context"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"runtime"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"tungo-app/vpn-backend/models"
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
// Unknown failures retain their message, but not unrelated configuration attributes.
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
		if record.Level < slog.LevelWarn {
			return nil
		}
		component = "CLIENT"
	}
	entry := NewEntry(strings.ToLower(record.Level.String()), record.Message)
	entry.Source, entry.Component = "CORE", component
	switch record.Message {
	case "session error, reconnecting":
		entry.Message += " · trigger=session_error · action=retry"
	case "keepalive: resume probe":
		entry.Message += " · trigger=resume · action=ping · timeout_ms=2500"
	case "keepalive: probe ok":
		entry.Message += " · trigger=resume · action=keep_running"
	case "keepalive: probe timed out":
		entry.Message += " · trigger=resume · action=stop_transport"
	}
	if !record.Time.IsZero() {
		entry.Time = record.Time.UTC().Format("2006-01-02T15:04:05.000Z")
	}
	add := func(attr slog.Attr) {
		if h.group != "" {
			return
		}
		if (attr.Key == "err" || attr.Key == "error") && attr.Value.Kind() == slog.KindAny {
			if err, ok := attr.Value.Any().(error); ok && err != nil {
				entry.Message += " · error=" + errorText(err)
			}
		}
	}
	for _, attr := range h.attrs {
		add(attr)
	}
	record.Attrs(func(attr slog.Attr) bool { add(attr); return true })
	if record.Level >= slog.LevelWarn {
		entry.Message += callTrace()
	}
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

// ErrorMessage keeps the original diagnostic and the logging call stack.
func ErrorMessage(err error) string {
	if err == nil {
		return ""
	}
	return errorText(err) + callTrace()
}

func errorText(err error) string {
	message := maskReleaseCredentials(err.Error())
	var errno syscall.Errno
	if errors.As(err, &errno) {
		message += fmt.Sprintf(" (errno=%d)", errno)
	}
	return message
}

// Capture the logging goroutine before handing the entry to the async writer.
// CallersFrames includes inlined calls without dumping argument values.
func callTrace() string {
	pcs := make([]uintptr, 32)
	for {
		n := runtime.Callers(3, pcs)
		if n < len(pcs) {
			pcs = pcs[:n]
			break
		}
		pcs = make([]uintptr, len(pcs)*2)
	}
	var trace strings.Builder
	frames := runtime.CallersFrames(pcs)
	for {
		frame, more := frames.Next()
		fmt.Fprintf(&trace, "\n  at %s (%s:%d)", frame.Function, frame.File, frame.Line)
		if !more {
			return trace.String()
		}
	}
}

var coreMessages = map[string]string{
	"starting client":                                           "CLIENT",
	"VPN session failed":                                        "CLIENT",
	"failed to clean stale tunnel state":                        "TUN",
	"tunneling traffic via TUN device":                          "TUN",
	"domain lookup":                                             "DNS",
	"stale dns cleanup failed":                                  "DNS",
	"failed to configure DNS":                                   "DNS",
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
	"write to TCP failed, packet dropped":                       "TRANSPORT",
	"keepalive: send ping":                                      "TRANSPORT",
	"keepalive: resume probe":                                   "TRANSPORT",
	"keepalive: probe ok":                                       "TRANSPORT",
	"keepalive: probe timed out":                                "TRANSPORT",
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
