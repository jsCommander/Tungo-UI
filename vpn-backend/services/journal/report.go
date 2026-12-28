package journal

import (
	"regexp"
	"strings"
	"unicode/utf8"

	"tungo-app/internal/errorreport"
	"tungo-app/vpn-backend/models"
)

var rejectedHTTP = regexp.MustCompile(`^Request completed: [A-Z]+ /[^ ]+ · HTTP 4\d\d · `)

// Select incident context independently of how messages are redacted.
func IncludeInReport(e models.JournalEntry) bool {
	if e.Level == "error" {
		return true
	}
	if e.Component == "TELEMETRY" {
		return false
	}
	switch e.Level {
	case "warn":
		return true
	case "debug":
		return e.Component == "STATUS" || (e.Component == "HTTP" && rejectedHTTP.MatchString(e.Message))
	case "info":
		switch e.Source {
		case "UI":
			return e.Component == "CONNECTION" || (e.Component == "APP" && strings.HasPrefix(e.Message, "Interface opened"))
		case "CORE":
			return !strings.HasPrefix(e.Message, "domain lookup")
		}
		switch e.Component {
		case "DIAGNOSTICS":
			return strings.Contains(e.Message, ": Result: ") || strings.Contains(e.Message, ": Blocklist result: ")
		case "VPN", "BACKEND", "ANDROID", "ROUTING", "PROFILES", "":
			return true
		}
	}
	return false
}

// Remove sensitive values, regardless of the diagnostic's wording or code.
var sensitive = regexp.MustCompile(strings.Join([]string{
	`(?i)-----BEGIN [^-]*PRIVATE KEY-----[\s\S]*`,
	`(?i)\b(?:authorization|cookie|bearer|(?:access[_-]?|refresh[_-]?)?token|password|passwd|secret|(?:api|private|preshared)[_ -]?key)\b["']?\s*[:= ]\s*[^·\r\n]*`,
	`(?i)[a-z][a-z0-9+.-]*://[^\s·]+`,
	`[^\s@]+@[^\s@]+`,
	`(?:\d{1,3}\.){3}\d{1,3}(?:/\d+|:\d+)?`,
	`(?i)\[?(?:[a-f0-9]{0,4}:){2,}[a-f0-9:.]*(?:%[\w.-]+)?\]?(?:/\d+|:\d+)?`,
	`(?i)\b(?:[a-z0-9-]+\.)+[a-z]{2,}\b(?::\d+)?`,
	`(?:[a-zA-Z]:[\\/]|\\\\|/[^/\s]+/)[^·\r\n]*`,
	`[a-zA-Z0-9+/]{40,}={0,2}`,
}, "|"))

func ReportMessage(e models.JournalEntry) string {
	m := e.Message
	if e.Source == "UI" && e.Component == "JOURNAL" {
		// The document picker can supply an arbitrary exception or destination.
		m, _, _ = strings.Cut(m, ": ")
	}
	// Godot source locations are validated at ingestion. A script name can
	// look like a hostname (e.g. main.gd).
	var location string
	if e.Source == "UI" && e.Component == "GODOT" {
		prefix, detail, ok := strings.Cut(m, ": ")
		if ok && engineLocation.MatchString(detail) {
			m, location = prefix, ": "+detail
		}
	}
	m = sensitive.ReplaceAllString(m, "[redacted]")
	if e.ProfileName != "" {
		m = strings.ReplaceAll(m, e.ProfileName, "[profile]")
	}
	m += location
	if len(m) > errorreport.MaxMessageBytes {
		n := errorreport.MaxMessageBytes - len("…")
		for !utf8.RuneStart(m[n]) {
			n--
		}
		m = m[:n] + "…"
	}
	return m
}
