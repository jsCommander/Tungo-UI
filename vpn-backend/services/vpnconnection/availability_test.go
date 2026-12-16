package vpnconnection

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"sync/atomic"
	"testing"

	"tungo-app/vpn-backend/models"
)

func TestAvailabilityValidatesEachResponseIndependently(t *testing.T) {
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/ip":
			fmt.Fprint(w, `{"ip":"8.8.8.8"}`)
		case "/youtube":
			w.WriteHeader(http.StatusNoContent)
		case "/discord":
			fmt.Fprint(w, `{"url":"wss://unrelated.example"}`)
		default:
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	report := checkAvailability(t.Context(), server.Client(), availabilityEndpoints{
		ip: server.URL + "/ip", youtube: server.URL + "/youtube", discord: server.URL + "/discord",
	})
	if report.PublicIP != "8.8.8.8" || report.YouTube.State != models.ProbeOK || report.Discord.State != models.ProbeUnexpected {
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
	result := measureEndpoint(context.Background(), client, server.URL, func(*http.Response) bool { return true })
	if result.State != models.ProbeUnreachable || requests.Load() != 0 {
		t.Fatalf("failed binding produced result %+v and %d direct requests", result, requests.Load())
	}
}
