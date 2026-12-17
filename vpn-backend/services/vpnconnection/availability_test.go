package vpnconnection

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"net/url"
	"os"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"testing"

	"tungo-app/vpn-backend/models"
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
	systemClient := availabilityHTTPClient(nil)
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
	report := checkAvailability(t.Context(), server.Client(), systemClient, endpoints, log)
	if report.Discord.State != models.ProbeInterrupted || report.Discord.ReceivedBytes != 16*1024 || report.Discord.ExpectedBytes != controlDownloadBytes ||
		report.YouTube.State != models.ProbeOK || report.YouTube.ReceivedBytes != controlDownloadBytes ||
		report.ListStatus != "listed" {
		t.Fatalf("unexpected report: %+v", report)
	}
	logText := strings.Join(lines, "\n")
	for _, entry := range []string{"debug Discord: HTTP 200", "debug Discord: Reading response: Response ended before the expected byte count",
		"warn Discord: Result: interrupted; received 16384 bytes, expected 65536 bytes",
		"info YouTube: Result: ok", "warn Cheburcheck: Blocklist result: listed"} {
		if !strings.Contains(logText, entry) {
			t.Errorf("missing diagnostic %q in:\n%s", entry, logText)
		}
	}
	if strings.Contains(logText, server.Listener.Addr().String()) {
		t.Errorf("diagnostics include the remote address:\n%s", logText)
	}
	report = checkAvailability(t.Context(), nil, systemClient, endpoints, log)
	if report.ListStatus != "listed" || report.YouTube.State == models.ProbeOK || report.Discord.State == models.ProbeOK {
		t.Fatalf("unexpected report without tunnel client: %+v", report)
	}
}

type rejectProbeBinding struct{}

func (rejectProbeBinding) BindAvailabilitySocket(string, uintptr, netip.Addr, string) error {
	return errors.New("tunnel disappeared")
}

func TestAvailabilityDoesNotDialWithoutTunnelBinding(t *testing.T) {
	var requests atomic.Int64
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		requests.Add(1)
		w.WriteHeader(http.StatusNoContent)
	}))
	defer server.Close()

	dial := boundAvailabilityDialer(netip.MustParseAddr("127.0.0.1"), "4", []string{"127.0.0.1:53"}, "test", rejectProbeBinding{}, nil)
	client := availabilityHTTPClient(dial)
	var failure string
	result := probeTransfer(context.Background(), client, server.URL, func(level, message string) {
		if level == "error" {
			failure = message
		}
	})
	if result.State != models.ProbeUnreachable || requests.Load() != 0 {
		t.Fatalf("failed binding produced result %+v and %d direct requests", result, requests.Load())
	}
	if failure != "Could not bind socket to the VPN tunnel" {
		t.Errorf("expected safe binding error, got %q", failure)
	}
}

type probeNetworkFixture struct {
	lookups []string
	binds   int
}

func (fixture *probeNetworkFixture) LookupAvailabilityIP(_ context.Context, _ netip.Addr, host string) ([]netip.Addr, error) {
	fixture.lookups = append(fixture.lookups, host)
	if host == "localhost" {
		return nil, &net.DNSError{IsNotFound: true}
	}
	return []netip.Addr{netip.MustParseAddr("127.0.0.1")}, nil
}

func (fixture *probeNetworkFixture) BindAvailabilitySocket(string, uintptr, netip.Addr, string) error {
	fixture.binds++
	return nil
}

func TestAvailabilityUsesPlatformDNSAndKeepsHTTPSBound(t *testing.T) {
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !strings.HasPrefix(r.Host, "example.com:") {
			t.Errorf("request lost the original host: %q", r.Host)
		}
		fmt.Fprint(w, "control bytes")
	}))
	defer server.Close()
	fixture := &probeNetworkFixture{}
	source := netip.MustParseAddr("127.0.0.1")
	dial := boundAvailabilityDialer(source, "4", nil, "test", fixture, fixture)
	client := availabilityHTTPClient(dial)
	client.Transport.(*http.Transport).TLSClientConfig = server.Client().Transport.(*http.Transport).TLSClientConfig
	log := func(string, string) {}

	for host, want := range map[string]models.VPNProbeState{
		"example.com": models.ProbeOK,
		"localhost":   models.ProbeUnreachable,
	} {
		endpoint := strings.Replace(server.URL, source.String(), host, 1)
		if got := probeTransfer(t.Context(), client, endpoint, log); got.State != want {
			t.Fatalf("%s: got %+v, want %q", host, got, want)
		}
	}
	if len(fixture.lookups) != 2 || fixture.binds != 1 {
		t.Fatalf("expected a VPN lookup for both hosts and only one bound socket, got %+v", fixture)
	}
}

func TestAvailabilityLogsErrnoWithoutEndpoint(t *testing.T) {
	err := &url.Error{
		Op: "Get", URL: "https://private.example/check?target=private",
		Err: &net.OpError{
			Op: "dial", Net: "tcp", Addr: &net.TCPAddr{IP: net.ParseIP("192.0.2.7"), Port: 443},
			Err: os.NewSyscallError("connect", syscall.ENETUNREACH),
		},
	}
	message := availabilityError(err)
	if !strings.Contains(message, syscall.ENETUNREACH.Error()) ||
		!strings.Contains(message, fmt.Sprintf("errno %d", int(syscall.ENETUNREACH))) ||
		strings.Contains(message, "private") || strings.Contains(message, "192.0.2.7") {
		t.Fatalf("unexpected diagnostic: %q", message)
	}
}

type probeDiagnosticError struct{}

func (probeDiagnosticError) Error() string { return "private network details" }
func (probeDiagnosticError) AvailabilityDiagnostic() string {
	return "Android VPN network lookup (IPv4): Android returned networks but none marked as VPN"
}

func TestAvailabilityLogsSafePlatformDiagnostic(t *testing.T) {
	detail := probeDiagnosticError{}
	for _, test := range []struct {
		err  error
		want string
	}{
		{detail, detail.AvailabilityDiagnostic()},
		{fmt.Errorf("%w: %w", errAvailabilityBind, detail), "Could not bind socket to the VPN tunnel: " + detail.AvailabilityDiagnostic()},
	} {
		wrapped := &url.Error{Op: "Get", URL: "https://private.example/", Err: test.err}
		if got := availabilityError(wrapped); got != test.want {
			t.Errorf("got %q, want %q", got, test.want)
		}
	}
}
