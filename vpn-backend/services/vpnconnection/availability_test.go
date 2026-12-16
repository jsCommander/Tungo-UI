package vpnconnection

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"strings"
	"sync/atomic"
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

	report := checkAvailability(t.Context(), server.Client(), availabilityEndpoints{
		vps: server.URL + "/vps", youtube: server.URL + "/youtube",
		discord: server.URL + "/discord", lists: server.URL + "/lists",
	})
	if report.VPS.State != models.ProbeInterrupted || report.VPS.ReceivedBytes != 16*1024 || report.VPS.ExpectedBytes != controlDownloadBytes ||
		report.YouTube.State != models.ProbeOK || report.YouTube.ReceivedBytes != controlDownloadBytes ||
		report.Discord.State != models.ProbeOK || report.Discord.ReceivedBytes != 24*1024 || report.ListStatus != "listed" {
		t.Fatalf("unexpected report: %+v", report)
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

	client := boundAvailabilityClient(netip.MustParseAddr("127.0.0.1"), "4", []string{"127.0.0.1:53"}, "test", rejectProbeBinding{})
	result := probeTransfer(context.Background(), client, server.URL)
	if result.State != models.ProbeUnreachable || requests.Load() != 0 {
		t.Fatalf("failed binding produced result %+v and %d direct requests", result, requests.Load())
	}
}
