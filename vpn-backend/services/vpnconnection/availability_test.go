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
		case "/vps":
			w.Header().Set("Content-Length", "65536")
			fmt.Fprint(w, strings.Repeat("x", 16*1024))
		case "/youtube":
			fmt.Fprint(w, strings.Repeat("x", 80*1024))
		case "/discord":
			fmt.Fprint(w, strings.Repeat("x", 24*1024))
		case "/lists":
			fmt.Fprint(w, `{"target":"vpn.example","blocked":true}`)
		default:
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	var logMu sync.Mutex
	var lines []string
	report := checkAvailability(t.Context(), server.Client(), availabilityEndpoints{
		vps: server.URL + "/vps", youtube: server.URL + "/youtube",
		discord: server.URL + "/discord", lists: server.URL + "/lists",
	}, func(level, message string) {
		logMu.Lock()
		defer logMu.Unlock()
		lines = append(lines, level+" "+message)
	})
	if report.VPS.State != models.ProbeInterrupted || report.VPS.ReceivedBytes != 16*1024 || report.VPS.ExpectedBytes != controlDownloadBytes ||
		report.YouTube.State != models.ProbeOK || report.YouTube.ReceivedBytes != controlDownloadBytes ||
		report.Discord.State != models.ProbeOK || report.Discord.ReceivedBytes != 24*1024 || report.ListStatus != "listed" {
		t.Fatalf("unexpected report: %+v", report)
	}
	logText := strings.Join(lines, "\n")
	for _, entry := range []string{"debug VPS: HTTP 200", "debug VPS: Reading response: Response ended before the expected byte count",
		"warn VPS: Result: interrupted; received 16384 bytes, expected 65536 bytes",
		"info YouTube: Result: ok", "warn Cheburcheck: Blocklist result: listed"} {
		if !strings.Contains(logText, entry) {
			t.Errorf("missing diagnostic %q in:\n%s", entry, logText)
		}
	}
	if strings.Contains(logText, server.Listener.Addr().String()) {
		t.Errorf("diagnostics include the remote address:\n%s", logText)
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
