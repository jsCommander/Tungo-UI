package journal

import (
	"regexp"
	"strings"

	"tungo-app/vpn-backend/models"
)

var rejectedHTTP = regexp.MustCompile(`^Request completed: [A-Z]+ /[^ ]+ · HTTP 4\d\d · `)
var probeResult = regexp.MustCompile(`^(YouTube|Discord): Result: (ok|timeout|unreachable|unexpected_response|unavailable|interrupted); received \d+ bytes, expected -?\d+ bytes; [0-9.]+(ms|s)$`)
var blocklistResult = regexp.MustCompile(`^Cheburcheck: Blocklist result: (listed|not_listed|unavailable)$`)

// Context selection is independent of the trigger. Keep every error, even
// from an unfamiliar component, and keep the full journal on the device.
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
		if e.Source == "UI" {
			return e.Component == "CONNECTION" || (e.Component == "APP" && strings.HasPrefix(e.Message, "Interface opened"))
		}
		if e.Source == "CORE" {
			name, _, _ := strings.Cut(e.Message, " · error=")
			_, ok := coreMessages[name]
			return ok && name != "domain lookup"
		}
		switch e.Component {
		case "DIAGNOSTICS":
			return probeResult.MatchString(e.Message) || blocklistResult.MatchString(e.Message)
		case "VPN", "BACKEND", "ANDROID", "ROUTING", "PROFILES", "":
			return ReportMessage(e) != "[details omitted]"
		}
	}
	return false
}

// Only audited formats cross the device boundary. Keep unknown events in
// chronological order but never forward arbitrary exception text.
var bodyPatterns = []*regexp.Regexp{
	probeResult, blocklistResult,
	regexp.MustCompile(`^VPN state: [a-z_]+ → [a-z_]+$`),
	regexp.MustCompile(`^(TunGo backend started: |Connect requested; waiting for the network process · |Interface opened: )version=(development|\d+\.\d+\.\d+)$`),
	regexp.MustCompile(`^Request (received|completed): (GET|PUT|POST|DELETE|PATCH) /(state|profiles(/\{id\})?|connect|disconnect|routing(/apply)?|sessions|settings|shutdown)( · HTTP \d{3} · \d+ ms( · code: \d+_[a-z_]+)?)?$`),
	regexp.MustCompile(`^(YouTube|Discord|Cheburcheck): (Resolving DNS|Opening TCP connection|TLS handshake started|DNS lookup failed|DNS timed out|DNS returned no address|Temporary DNS failure|HTTP \d{3}(; Content-Length: -?\d+)?|[A-Za-z ]+: succeeded|Request failed \(\*[a-z]+\.[a-zA-Z]+\))$`),
	regexp.MustCompile(`^Android VPN service (bound|created|entered foreground|left foreground|startup timed out|start requested · null_intent=(true|false) · flags=\d+|destroyed · foreground=(true|false) · active=(true|false))$`),
	regexp.MustCompile(`^Android (UI|VPN) process: (ANR|CRASH|CRASH_NATIVE)$`),
}
var publicCode = regexp.MustCompile(`(?:^| · code: )(\d{3}_[a-z_]+)(?:$|: )`)
var engineLocation = regexp.MustCompile(`^type=[0-9] file=[a-zA-Z0-9_]{1,80}\.(gd|cpp|h) line=[0-9]{1,9} function=[a-zA-Z0-9_]{1,80}$`)

func ReportMessage(e models.JournalEntry) string {
	m := e.Message
	if e.Source == "UI" {
		for _, item := range clientEvents {
			if item.component == e.Component && (m == item.message || strings.HasPrefix(m, item.message+": ")) {
				if e.Component == "GODOT" && engineLocation.MatchString(strings.TrimPrefix(m, item.message+": ")) {
					return m
				}
				return item.message
			}
		}
	}
	if e.Source == "CORE" {
		name, reason, _ := strings.Cut(m, " · error=")
		if _, ok := coreMessages[name]; ok {
			for _, cause := range []string{"UDP liveness timeout", "system resume inferred", "connection refused", "connection reset", "network unreachable", "host unreachable", "permission denied", "DNS timeout", "DNS name not found", "DNS lookup failed", "TLS certificate verification failed", "network timeout", "timeout", "broken pipe", "cancelled", "EOF", "connection closed", "Android TUN creation failed", "Android TUN configuration rejected", "no failover candidate"} {
				if strings.Contains(reason, cause) {
					return name + " · " + cause
				}
			}
			return name
		}
	}
	switch m {
	case "VPN connected", "VPN tunnel reconnecting", "Connecting", "VPN disconnected; network resources released",
		"Disconnect requested; waiting for network cleanup", "Previous VPN session was interrupted", "TunGo backend stopped",
		"Could not persist VPN recovery request", "Could not save VPN session result", "VPN recovery request cleared", "VPN recovery request saved",
		"VPN recovery skipped: session already active", "VPN recovery skipped: no requested interrupted session", "VPN recovery failed: could not start a new session",
		"VPN recovery started after Android service restart", "Routing settings saved", "Reconnecting VPN to apply routing settings",
		"Application settings saved", "Profile added", "Profile updated", "Profile deleted", "Android VPN permission revoked",
		"Diagnostic probes started", "Probes cancelled: VPN session ended or is reconnecting", "VPN disconnect requested from Android notification":
		return m
	}
	if len(m) <= 512 {
		for _, pattern := range bodyPatterns {
			if pattern.MatchString(m) {
				return m
			}
		}
	}
	if match := publicCode.FindStringSubmatch(m); match != nil && models.PublicErrorCode(match[1][4:]).String() == match[1] {
		return match[1]
	}
	return "[details omitted]"
}
