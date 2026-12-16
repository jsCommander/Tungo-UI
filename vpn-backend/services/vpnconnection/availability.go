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
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"tungo-app/vpn-backend/models"
	"tungo/vpn"
)

const (
	availabilityTimeout  = 8 * time.Second
	controlDownloadBytes = 64 * 1024
	youtubeDownloadURL   = "https://i.ytimg.com/vi/LXb3EKWsInQ/maxresdefault.jpg"
	discordDownloadURL   = "https://discord.com/assets/favicon.ico"
)

type availabilitySocketBinder interface {
	BindAvailabilitySocket(network string, fd uintptr, source netip.Addr, tunnelName string) error
}

type availabilityEndpoints struct {
	vps, youtube, discord, lists string
}

func (s *VPNConnectionManager) RefreshAvailability(requestID string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.snapshot.State != models.Connected || s.refreshAvailability == nil {
		return models.NewError("availability_unavailable", "Для проверки трафика подключите VPN.")
	}
	select {
	case s.refreshAvailability <- requestID:
		return nil
	default:
		return models.NewError("busy", "Проверка уже запланирована.")
	}
}

func (s *VPNConnectionManager) watchAvailability(ctx context.Context, config vpn.Configuration, addresses []string, sessionID string, binder availabilitySocketBinder, refresh <-chan string) {
	endpoints := availabilityEndpoints{
		youtube: youtubeDownloadURL,
		discord: discordDownloadURL,
	}
	server := config.WSSettings.Server
	host := server.Domain
	if host == "" {
		host = server.IPv4
	}
	if host == "" {
		host = server.IPv6
	}
	if host != "" {
		endpoints.vps = (&url.URL{
			Scheme: "https",
			Host:   net.JoinHostPort(host, strconv.Itoa(config.WSSettings.Port)),
			Path:   "/",
		}).String()
	}
	if host != "" {
		endpoints.lists = "https://cheburcheck.ru/api/v1/check?target=" + url.QueryEscape(host)
	}
	for {
		var requestID string
		select {
		case <-ctx.Done():
			return
		case requestID = <-refresh:
			if ctx.Err() != nil {
				return
			}
		}
		report := models.VPNAvailability{}
		if client := availabilityClient(config, addresses, binder); client != nil {
			report = checkAvailability(ctx, client, endpoints)
		}
		report.RequestID = requestID
		report.ManualCheckedAt = time.Now().UTC().Format(time.RFC3339Nano)
		if report.ListStatus == "" {
			report.ListStatus = "unavailable"
		}
		s.mu.Lock()
		if ctx.Err() != nil || s.snapshot.SessionID != sessionID || s.snapshot.State != models.Connected {
			s.mu.Unlock()
			return
		}
		s.snapshot.Availability = &report
		s.mu.Unlock()
		s.changed()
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
	report := models.VPNAvailability{}
	var tasks sync.WaitGroup
	tasks.Go(func() {
		report.VPS = probeTransfer(ctx, client, endpoints.vps)
	})
	tasks.Go(func() {
		report.YouTube = probeTransfer(ctx, client, endpoints.youtube)
	})
	tasks.Go(func() {
		report.Discord = probeTransfer(ctx, client, endpoints.discord)
	})
	if endpoints.lists != "" {
		tasks.Go(func() {
			report.ListStatus = probeBlocklists(ctx, client, endpoints.lists)
		})
	}
	tasks.Wait()
	return report
}

func probeBlocklists(ctx context.Context, client *http.Client, endpoint string) string {
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return "unavailable"
	}
	response, err := client.Do(request)
	if err != nil {
		return "unavailable"
	}
	defer response.Body.Close()
	var result struct {
		Blocked *bool `json:"blocked"`
	}
	if response.StatusCode != http.StatusOK ||
		json.NewDecoder(io.LimitReader(response.Body, 128<<10)).Decode(&result) != nil || result.Blocked == nil {
		return "unavailable"
	}
	if *result.Blocked {
		return "listed"
	}
	return "not_listed"
}

func probeTransfer(ctx context.Context, client *http.Client, endpoint string) models.VPNTransferProbe {
	probe := models.VPNTransferProbe{State: models.ProbeUnavailable}
	if endpoint == "" {
		return probe
	}
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return probe
	}
	request.Header.Set("Accept-Encoding", "identity")
	response, err := client.Do(request)
	if err != nil {
		probe.State = models.ProbeUnreachable
		var networkError net.Error
		if errors.As(err, &networkError) && networkError.Timeout() {
			probe.State = models.ProbeTimeout
		}
		return probe
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK || response.ContentLength == 0 {
		probe.State = models.ProbeUnexpected
		return probe
	}
	limit := int64(controlDownloadBytes)
	if response.ContentLength > 0 {
		probe.ExpectedBytes = min(response.ContentLength, limit)
		limit = probe.ExpectedBytes
	}
	probe.ReceivedBytes, err = io.CopyN(io.Discard, response.Body, limit)
	switch {
	case err == nil || (err == io.EOF && probe.ExpectedBytes == 0 && probe.ReceivedBytes > 0):
		probe.State = models.ProbeOK
		probe.ExpectedBytes = probe.ReceivedBytes
	case err == io.EOF && probe.ReceivedBytes == 0:
		probe.State = models.ProbeUnexpected
	default:
		probe.State = models.ProbeInterrupted
	}
	return probe
}
