package httpapi_test

import (
	"context"
	"net"
	"net/http"
	"sync/atomic"
	"testing"

	"tungo-app/vpn-backend/httpapi"
	"tungo-app/vpn-backend/models"
)

type tunnelSetupFixture struct{ requests atomic.Int32 }

func (s *tunnelSetupFixture) TunnelServiceStatus() (models.TunnelServiceStatus, error) {
	if s.requests.Load() > 1 {
		return models.TunnelServiceReady, nil
	}
	return models.TunnelServiceNeedsSetup, nil
}

func (s *tunnelSetupFixture) InstallTunnelService(context.Context) error {
	if s.requests.Add(1) == 1 {
		return models.NewError("macos_service_cancelled", "macOS cancelled the fixture setup")
	}
	return nil
}

func TestTunnelServiceRequiresAnAuthorizedInstallRequest(t *testing.T) {
	server, err := httpapi.New(newApplication(t, nil, false))
	if err != nil {
		t.Fatal(err)
	}
	setup := &tunnelSetupFixture{}
	server.ConfigureTunnelService(setup)
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		server.Close()
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(t.Context())
	done := make(chan error, 1)
	go func() { done <- server.Serve(ctx, listener) }()
	defer func() {
		cancel()
		if err := <-done; err != nil {
			t.Error(err)
		}
	}()
	const path = "/tunnel-service"
	client := apiClient{ctx: ctx, connection: server.InstanceLockInfo(listener)}
	unknown := client
	unknown.connection.Token = "invalid"
	if got := unknown.request(t, http.MethodPost, path, nil); got.Status != http.StatusForbidden {
		t.Fatalf("unauthorized setup: %d %s", got.Status, got.Body)
	}
	if got := client.request(t, http.MethodGet, path, nil); got.Status != http.StatusOK ||
		string(got.Body) != "{\"status\":\"needs_setup\"}\n" || setup.requests.Load() != 0 {
		t.Fatalf("read-only setup status: %d %s", got.Status, got.Body)
	}
	if got := client.request(t, http.MethodPost, path, nil); got.Status != http.StatusConflict ||
		string(got.Body) != "{\"code\":424}\n" {
		t.Fatalf("cancelled setup: %d %s", got.Status, got.Body)
	}
	if got := client.request(t, http.MethodPost, path, nil); got.Status != http.StatusOK ||
		string(got.Body) != "{\"status\":\"ready\"}\n" || setup.requests.Load() != 2 {
		t.Fatalf("confirmed setup: %d %s", got.Status, got.Body)
	}
}
