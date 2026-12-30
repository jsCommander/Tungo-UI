package journal

import (
	"net/netip"
	"net/url"
	"regexp"
	"slices"
	"strings"
	"unicode"
	"unicode/utf8"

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
		return e.Component == "STATUS" || (e.Component == "HTTP" && rejectedHTTP.MatchString(e.Message)) ||
			(e.Source == "CORE" && strings.Contains(e.Message, " · error=")) ||
			(e.Component == "DIAGNOSTICS" && strings.Contains(e.Message, "\n  at "))
	case "info":
		switch e.Source {
		case "UI":
			return e.Component == "CONNECTION" || e.Component == "JOURNAL" || (e.Component == "APP" && strings.HasPrefix(e.Message, "Interface opened"))
		case "CORE":
			return !strings.HasPrefix(e.Message, "domain lookup")
		}
		switch e.Component {
		case "DIAGNOSTICS":
			return strings.Contains(e.Message, ": Result: ") || strings.Contains(e.Message, ": Blocklist result: ")
		case "VPN", "TUN", "PLATFORM", "BACKEND", "ANDROID", "MACOS", "WINDOWS", "LINUX", "ROUTING", "PROFILES", "":
			return true
		}
	}
	return false
}

// The session can end and the profile can disappear before an incident is
// collected. Capture only the changed report text while the server is known.
func (j *Journal) SetVPNServer(hosts ...string) {
	var values []string
	for _, host := range hosts {
		host = strings.TrimSuffix(host, ".")
		if host == "" {
			continue
		}
		values = append(values, host, url.QueryEscape(host))
		if addr, err := netip.ParseAddr(host); err == nil {
			values = append(values, addr.String(), url.QueryEscape(addr.String()))
		}
	}
	slices.Sort(values)
	values = slices.Compact(values)
	slices.SortFunc(values, func(a, b string) int { return len(b) - len(a) })
	for i := range values {
		values[i] = regexp.QuoteMeta(values[i])
	}
	var server *regexp.Regexp
	if len(values) != 0 {
		server = regexp.MustCompile("(?i)" + strings.Join(values, "|"))
	}
	j.server.Store(server)
}

// Match complete names, not a short profile name inside a function or an
// address prefix inside a different IP.
func replaceName(text string, names *regexp.Regexp, replacement string) string {
	var out strings.Builder
	last := 0
	for _, span := range names.FindAllStringIndex(text, -1) {
		before, _ := utf8.DecodeLastRuneInString(text[:span[0]])
		after, _ := utf8.DecodeRuneInString(text[span[1]:])
		if unicode.IsLetter(before) || unicode.IsDigit(before) || unicode.IsLetter(after) || unicode.IsDigit(after) {
			continue
		}
		out.WriteString(text[last:span[0]])
		out.WriteString(replacement)
		last = span[1]
	}
	if last == 0 {
		return text
	}
	out.WriteString(text[last:])
	return out.String()
}

func (j *Journal) prepareReport(entry *models.JournalEntry) {
	if server := j.server.Load(); server != nil && IncludeInReport(*entry) {
		if masked := replaceName(entry.Message, server, "[vpn-server]"); masked != entry.Message {
			entry.ReportMessage = masked
		}
	}
}

// Go's network errors identify the actual peer even when DNS rotated between
// attempts. Only match the remote side of VPN sockets, never a local address.
var remotePeer = regexp.MustCompile(`(\bdial (?:tcp|udp)[46]? |\b(?:read|write) (?:tcp|udp)[46]? \S+?->)(\[[0-9a-fA-F:%.]+\]|[0-9.]+)(:[0-9]+)`)
var checkTarget = regexp.MustCompile(`(https://cheburcheck\.ru/api/v1/check\?target=)[^&\s"'·]+`)

// Only GitHub release redirects carry these download credentials. Preserve
// the filename, expiration and other query parameters, including their order.
var releaseURL = regexp.MustCompile(`(?i)https://release-assets\.githubusercontent\.com(?::443)?/[^\s"'?#]*\?[^\s"'#]+`)
var releaseCredential = regexp.MustCompile(`([?&](?:sig|jwt)=)[^&]*`)

func maskReleaseCredentials(message string) string {
	if !strings.Contains(message, "://") {
		return message
	}
	return releaseURL.ReplaceAllStringFunc(message, func(address string) string {
		return releaseCredential.ReplaceAllString(address, "${1}[redacted]")
	})
}

func ReportMessage(e models.JournalEntry) string {
	m := e.Message
	if e.ReportMessage != "" {
		m = e.ReportMessage
	}
	if e.ProfileName != "" && strings.Contains(m, e.ProfileName) {
		m = replaceName(m, regexp.MustCompile(regexp.QuoteMeta(e.ProfileName)), "[profile]")
	}
	if (e.Source == "CORE" && e.Component != "DNS") || e.Component == "TUN" || e.Component == "VPN" {
		m = remotePeer.ReplaceAllString(m, "${1}[vpn-server]${3}")
	}
	if e.Component == "DIAGNOSTICS" {
		m = checkTarget.ReplaceAllString(m, "${1}[vpn-server]")
	}
	return maskReleaseCredentials(m)
}
