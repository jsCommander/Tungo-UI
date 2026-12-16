package vpnconnection

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/utils"
	"tungo/vpn"
)

const (
	availabilityInterval = 5 * time.Minute
	availabilityTimeout  = 8 * time.Second
)

type availabilitySocketBinder interface {
	BindAvailabilitySocket(network string, fd uintptr, source netip.Addr, tunnelName string) error
}

type availabilityEndpoints struct {
	ip, youtube, discord string
}

func (s *VPNConnectionManager) watchAvailability(ctx context.Context, config vpn.Configuration, addresses []string, sessionID string, binder availabilitySocketBinder) {
	ticker := time.NewTicker(availabilityInterval)
	defer ticker.Stop()
	endpoints := availabilityEndpoints{
		ip:      "https://api64.ipify.org?format=json",
		youtube: "https://www.youtube.com/generate_204",
		discord: "https://discord.com/api/v10/gateway",
	}
	for ctx.Err() == nil {
		report := models.VPNAvailability{
			CheckedAt: utils.UTCTimestamp(time.Now()),
			YouTube:   models.VPNEndpointProbe{State: models.ProbeUnavailable},
			Discord:   models.VPNEndpointProbe{State: models.ProbeUnavailable},
		}
		if client := availabilityClient(config, addresses, binder); client != nil {
			report = checkAvailability(ctx, client, endpoints)
		}
		s.mu.Lock()
		if ctx.Err() != nil || s.snapshot.SessionID != sessionID || s.snapshot.State != models.Connected {
			s.mu.Unlock()
			return
		}
		for _, probe := range []models.VPNEndpointProbe{report.YouTube, report.Discord} {
			if probe.State != models.ProbeUnavailable {
				s.probeAttempts++
			}
			if probe.State == models.ProbeTimeout {
				s.probeTimeouts++
			}
		}
		report.Attempts, report.Timeouts = s.probeAttempts, s.probeTimeouts
		s.snapshot.Availability = &report
		s.mu.Unlock()
		s.changed()
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
		}
	}
}

func availabilityClient(config vpn.Configuration, addresses []string, binder availabilitySocketBinder) *http.Client {
	settings, err := config.ActiveSettings()
	if err != nil {
		return nil
	}
	for _, address := range addresses {
		source, err := netip.ParseAddr(address)
		if err != nil {
			continue
		}
		servers, family := settings.DNSv6, "6"
		if source.Is4() {
			servers, family = settings.DNSv4, "4"
		}
		var dns []string
		for _, server := range servers {
			if addr, err := netip.ParseAddr(server); err == nil && addr.Is4() == source.Is4() {
				dns = append(dns, net.JoinHostPort(addr.String(), "53"))
			}
		}
		if len(dns) != 0 {
			return boundAvailabilityClient(source, family, dns, settings.TunName, binder)
		}
	}
	return nil
}

func boundAvailabilityClient(source netip.Addr, family string, dns []string, tunnelName string, binder availabilitySocketBinder) *http.Client {
	bind := func(network, _ string, raw syscall.RawConn) error {
		var bindErr error
		if err := raw.Control(func(fd uintptr) {
			bindErr = binder.BindAvailabilitySocket(network, fd, source, tunnelName)
		}); err != nil {
			return err
		}
		return bindErr
	}
	ip := net.IP(source.AsSlice())
	var nextServer atomic.Uint64
	resolver := &net.Resolver{PreferGo: true, Dial: func(ctx context.Context, network, _ string) (net.Conn, error) {
		// Use only tunnel DNS. Never fall back to the host resolver or an unbound socket.
		var local net.Addr = &net.UDPAddr{IP: ip}
		protocol := "udp"
		if strings.HasPrefix(network, "tcp") {
			local, protocol = &net.TCPAddr{IP: ip}, "tcp"
		}
		dialer := net.Dialer{LocalAddr: local, Control: bind, Timeout: 2 * time.Second}
		// A UDP dial can succeed even when a DNS server never replies.
		// Rotate the starting server so resolver retries can use another.
		first := int((nextServer.Add(1) - 1) % uint64(len(dns)))
		var lastErr error
		for offset := range dns {
			server := dns[(first+offset)%len(dns)]
			conn, err := dialer.DialContext(ctx, protocol+family, server)
			if err == nil {
				return conn, nil
			}
			lastErr = err
		}
		return nil, lastErr
	}}
	dialer := net.Dialer{LocalAddr: &net.TCPAddr{IP: ip}, Control: bind, Resolver: resolver}
	return &http.Client{
		Timeout: availabilityTimeout,
		Transport: &http.Transport{
			DisableKeepAlives: true,
			DialContext: func(ctx context.Context, _, target string) (net.Conn, error) {
				return dialer.DialContext(ctx, "tcp"+family, target)
			},
		},
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
}

func checkAvailability(ctx context.Context, client *http.Client, endpoints availabilityEndpoints) models.VPNAvailability {
	report := models.VPNAvailability{CheckedAt: utils.UTCTimestamp(time.Now())}
	var tasks sync.WaitGroup
	tasks.Go(func() {
		measureEndpoint(ctx, client, endpoints.ip, func(response *http.Response) bool {
			var body struct{ IP string }
			if response.StatusCode != http.StatusOK || json.NewDecoder(io.LimitReader(response.Body, 4096)).Decode(&body) != nil {
				return false
			}
			address, err := netip.ParseAddr(body.IP)
			if err != nil || !address.IsGlobalUnicast() || address.IsPrivate() {
				return false
			}
			report.PublicIP = address.String()
			return true
		})
	})
	tasks.Go(func() {
		report.YouTube = measureEndpoint(ctx, client, endpoints.youtube, func(response *http.Response) bool {
			return response.StatusCode == http.StatusNoContent
		})
	})
	tasks.Go(func() {
		report.Discord = measureEndpoint(ctx, client, endpoints.discord, func(response *http.Response) bool {
			var body struct{ URL string }
			if response.StatusCode != http.StatusOK || json.NewDecoder(io.LimitReader(response.Body, 4096)).Decode(&body) != nil {
				return false
			}
			gateway, err := url.Parse(body.URL)
			return err == nil && gateway.Scheme == "wss" && gateway.Hostname() == "gateway.discord.gg"
		})
	})
	tasks.Wait()
	return report
}

func measureEndpoint(ctx context.Context, client *http.Client, endpoint string, valid func(*http.Response) bool) models.VPNEndpointProbe {
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return models.VPNEndpointProbe{State: models.ProbeUnavailable}
	}
	start := time.Now()
	response, err := client.Do(request)
	if err != nil {
		var networkError net.Error
		if errors.As(err, &networkError) && networkError.Timeout() {
			return models.VPNEndpointProbe{State: models.ProbeTimeout}
		}
		return models.VPNEndpointProbe{State: models.ProbeUnreachable}
	}
	defer response.Body.Close()
	if !valid(response) {
		return models.VPNEndpointProbe{State: models.ProbeUnexpected}
	}
	return models.VPNEndpointProbe{State: models.ProbeOK, LatencyMS: time.Since(start).Milliseconds()}
}
