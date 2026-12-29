package vpnconnection

import (
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"strings"
	"sync"
	"syscall"
	"testing"

	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
)

func TestAvailabilityValidatesEachResponseIndependently(t *testing.T) {
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/youtube":
			fmt.Fprint(w, strings.Repeat("x", 80*1024))
		case "/discord":
			w.Header().Set("Content-Length", "65536")
			fmt.Fprint(w, strings.Repeat("x", 16*1024))
		default:
			http.NotFound(w, r)
		}
	}))
	defer server.Close()
	listsServer := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/lists" {
			t.Errorf("unexpected system request: %s", r.URL.Path)
			http.NotFound(w, r)
			return
		}
		fmt.Fprint(w, `{"target":"vpn.example","blocked":true}`)
	}))
	defer listsServer.Close()

	var logMu sync.Mutex
	var lines []string
	endpoints := availabilityEndpoints{
		youtube: server.URL + "/youtube",
		discord: server.URL + "/discord",
		lists:   listsServer.URL + "/lists",
	}
	log := func(level, message string) {
		logMu.Lock()
		defer logMu.Unlock()
		lines = append(lines, level+" "+message)
	}
	report := checkAvailability(t.Context(), server.Client(), endpoints, log)
	if report.Discord.State != models.ProbeInterrupted || report.Discord.ReceivedBytes != 16*1024 || report.Discord.ExpectedBytes != controlDownloadBytes ||
		report.YouTube.State != models.ProbeOK || report.YouTube.ReceivedBytes != controlDownloadBytes ||
		report.ListStatus != "listed" {
		t.Fatalf("unexpected report: %+v", report)
	}
	logText := strings.Join(lines, "\n")
	for _, entry := range []string{"debug Discord: HTTP 200", "debug Discord: Reading response: unexpected EOF",
		"warn Discord: Result: interrupted; received 16384 bytes, expected 65536 bytes",
		"info YouTube: Result: ok", "warn Cheburcheck: Blocklist result: listed"} {
		if !strings.Contains(logText, entry) {
			t.Errorf("missing diagnostic %q in:\n%s", entry, logText)
		}
	}
}

func TestAvailabilityUsesSystemHTTPSWithoutTunnelAddresses(t *testing.T) {
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/lists" {
			fmt.Fprint(w, `{"blocked":false}`)
			return
		}
		fmt.Fprint(w, "control bytes")
	}))
	defer server.Close()
	client := availabilityHTTPClient()
	client.Transport.(*http.Transport).TLSClientConfig = server.Client().Transport.(*http.Transport).TLSClientConfig
	endpoints := availabilityEndpoints{youtube: server.URL + "/youtube", discord: server.URL + "/discord", lists: server.URL + "/lists"}
	result := checkAvailability(t.Context(), client, endpoints, func(string, string) {})
	if result.YouTube.State != models.ProbeOK || result.Discord.State != models.ProbeOK || result.ListStatus != "not_listed" {
		t.Fatalf("system HTTPS probes failed: %+v", result)
	}
}

func TestAvailabilityLogsErrnoWithEndpoint(t *testing.T) {
	err := &url.Error{
		Op: "Get", URL: "https://private.example/check?target=private",
		Err: &net.OpError{
			Op: "dial", Net: "tcp", Addr: &net.TCPAddr{IP: net.ParseIP("192.0.2.7"), Port: 443},
			Err: os.NewSyscallError("connect", syscall.ENETUNREACH),
		},
	}
	message := journal.ErrorMessage(err)
	if !strings.Contains(message, err.Error()) ||
		!strings.Contains(message, fmt.Sprintf("errno=%d", int(syscall.ENETUNREACH))) {
		t.Fatalf("unexpected diagnostic: %q", message)
	}
}

func TestAvailabilityLogsDNSFailure(t *testing.T) {
	err := &net.DNSError{Name: "private.example", IsNotFound: true}
	if got := journal.ErrorMessage(err); !strings.Contains(got, err.Error()) {
		t.Errorf("unexpected DNS diagnostic: %q", got)
	}
}
