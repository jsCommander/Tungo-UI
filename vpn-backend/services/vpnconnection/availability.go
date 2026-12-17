package vpnconnection

import (
	"cmp"
	"context"
	"crypto/tls"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptrace"
	"net/netip"
	"net/url"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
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

type availabilityResolver interface {
	LookupAvailabilityIP(ctx context.Context, source netip.Addr, host string) ([]netip.Addr, error)
}

type availabilityDial func(context.Context, string, string) (net.Conn, error)

type availabilityEndpoints struct {
	youtube, discord, lists string
}

type availabilityLog func(level, message string)

var errAvailabilityBind = errors.New("availability socket binding failed")

func (s *VPNConnectionManager) RefreshAvailability(requestID string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.snapshot.State != models.Connected || s.refreshAvailability == nil {
		return models.NewError("availability_unavailable", "traffic probes require an active VPN session")
	}
	select {
	case s.refreshAvailability <- requestID:
		return nil
	default:
		return models.NewError("busy", "a probe run is already queued")
	}
}

func (s *VPNConnectionManager) watchAvailability(ctx context.Context, config vpn.Configuration, addresses []string, sessionID string, binder availabilitySocketBinder, refresh <-chan string) {
	endpoints := availabilityEndpoints{
		youtube: youtubeDownloadURL,
		discord: discordDownloadURL,
	}
	if settings, err := config.ActiveSettings(); err == nil {
		server := settings.Server
		if host := cmp.Or(server.Domain, server.IPv4, server.IPv6); host != "" {
			endpoints.lists = "https://cheburcheck.ru/api/v1/check?target=" + url.QueryEscape(host)
		}
	}
	systemClient := availabilityHTTPClient(nil)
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
		started := time.Now()
		log := func(level, message string) {
			entry := journal.NewEntry(level, message)
			entry.Component, entry.SessionID = "DIAGNOSTICS", sessionID
			s.journal.Append(entry)
		}
		log("info", "Diagnostic probes started")
		log("debug", fmt.Sprintf("Tunnel HTTPS: timeout %s, download limit %d bytes, direct fallback disabled",
			availabilityTimeout, controlDownloadBytes))
		s.changed()
		tunnelClient := availabilityClient(config, addresses, binder)
		report := checkAvailability(ctx, tunnelClient, systemClient, endpoints, log)
		if ctx.Err() != nil {
			log("warn", "Probes cancelled: VPN session ended or is reconnecting")
			s.changed()
			return
		}
		log("info", fmt.Sprintf("Diagnostic probes finished in %s", time.Since(started).Round(time.Millisecond)))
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
	var dialers []availabilityDial
	platformResolver, _ := binder.(availabilityResolver)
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
		if len(dns) != 0 || platformResolver != nil {
			dial := boundAvailabilityDialer(source, family, dns, settings.TunName, binder, platformResolver)
			if platformResolver == nil {
				return availabilityHTTPClient(dial)
			}
			dialers = append(dialers, dial)
		}
	}
	if len(dialers) == 0 {
		return nil
	}
	return availabilityHTTPClient(func(ctx context.Context, network, target string) (net.Conn, error) {
		var lastErr error
		for _, dial := range dialers {
			conn, err := dial(ctx, network, target)
			if err == nil {
				return conn, nil
			}
			if ctx.Err() != nil {
				return nil, ctx.Err()
			}
			lastErr = err
		}
		return nil, lastErr
	})
}

func boundAvailabilityDialer(source netip.Addr, family string, dns []string, tunnelName string, binder availabilitySocketBinder, platformResolver availabilityResolver) availabilityDial {
	bind := func(network, _ string, raw syscall.RawConn) error {
		var bindErr error
		if err := raw.Control(func(fd uintptr) {
			bindErr = binder.BindAvailabilitySocket(network, fd, source, tunnelName)
		}); err != nil {
			return err
		}
		if bindErr != nil {
			return fmt.Errorf("%w: %w", errAvailabilityBind, bindErr)
		}
		return nil
	}
	ip := net.IP(source.AsSlice())
	dialer := net.Dialer{LocalAddr: &net.TCPAddr{IP: ip}, Control: bind}
	if platformResolver != nil {
		return func(ctx context.Context, _, target string) (net.Conn, error) {
			host, port, err := net.SplitHostPort(target)
			if err != nil {
				return nil, err
			}
			if _, err := netip.ParseAddr(host); err == nil {
				return dialer.DialContext(ctx, "tcp"+family, target)
			}
			trace := httptrace.ContextClientTrace(ctx)
			if trace != nil && trace.DNSStart != nil {
				trace.DNSStart(httptrace.DNSStartInfo{Host: host})
			}
			addresses, err := platformResolver.LookupAvailabilityIP(ctx, source, host)
			if err == nil && len(addresses) == 0 {
				err = &net.DNSError{Err: "no address for the tunnel family", IsNotFound: true}
			}
			if trace != nil && trace.DNSDone != nil {
				trace.DNSDone(httptrace.DNSDoneInfo{Err: err})
			}
			if err != nil {
				return nil, err
			}
			for _, address := range addresses {
				if address.Is4() != source.Is4() {
					continue
				}
				conn, dialErr := dialer.DialContext(ctx, "tcp"+family, net.JoinHostPort(address.String(), port))
				if dialErr == nil {
					return conn, nil
				}
				err = dialErr
			}
			if err == nil {
				err = &net.DNSError{Err: "no address for the tunnel family", IsNotFound: true}
			}
			return nil, err
		}
	}
	var nextServer atomic.Uint64
	dialer.Resolver = &net.Resolver{PreferGo: true, Dial: func(ctx context.Context, network, _ string) (net.Conn, error) {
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
	return func(ctx context.Context, _, target string) (net.Conn, error) {
		return dialer.DialContext(ctx, "tcp"+family, target)
	}
}

func availabilityHTTPClient(dial availabilityDial) *http.Client {
	return &http.Client{
		Timeout: availabilityTimeout,
		Transport: &http.Transport{
			DisableKeepAlives: true,
			DialContext:       dial,
		},
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
}

func checkAvailability(ctx context.Context, tunnelClient, systemClient *http.Client, endpoints availabilityEndpoints, log availabilityLog) models.VPNAvailability {
	report := models.VPNAvailability{}
	run := func(name, endpoint string) models.VPNTransferProbe {
		started := time.Now()
		trace := availabilityTrace(log, name)
		trace("debug", "Download probe started")
		probe := probeTransfer(ctx, tunnelClient, endpoint, trace)
		level := "info"
		if probe.State != models.ProbeOK {
			level = "warn"
		}
		trace(level, fmt.Sprintf("Result: %s; received %d bytes, expected %d bytes; %s",
			probe.State, probe.ReceivedBytes, probe.ExpectedBytes, time.Since(started).Round(time.Millisecond)))
		return probe
	}
	var tasks sync.WaitGroup
	if tunnelClient != nil {
		tasks.Go(func() {
			report.YouTube = run("YouTube", endpoints.youtube)
		})
		tasks.Go(func() {
			report.Discord = run("Discord", endpoints.discord)
		})
	} else {
		log("error", "No usable tunnel address or DNS configuration for download probes")
	}
	if endpoints.lists != "" {
		tasks.Go(func() {
			trace := availabilityTrace(log, "Cheburcheck")
			trace("debug", "Blocklist check started using system routing")
			report.ListStatus = probeBlocklists(ctx, systemClient, endpoints.lists, trace)
			level := "info"
			if report.ListStatus != "not_listed" {
				level = "warn"
			}
			trace(level, "Blocklist result: "+report.ListStatus)
		})
	} else {
		availabilityTrace(log, "Cheburcheck")("warn", "Skipped: no VPS address configured")
	}
	tasks.Wait()
	return report
}

func availabilityTrace(log availabilityLog, name string) availabilityLog {
	return func(level, message string) {
		if log != nil {
			log(level, name+": "+message)
		}
	}
}

func probeBlocklists(ctx context.Context, client *http.Client, endpoint string, log availabilityLog) string {
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		log("error", "Could not create HTTPS request")
		return "unavailable"
	}
	response, err := client.Do(traceAvailabilityRequest(request, log, false))
	if err != nil {
		log("error", availabilityError(err))
		return "unavailable"
	}
	defer response.Body.Close()
	log("debug", fmt.Sprintf("HTTP %d", response.StatusCode))
	var result struct {
		Blocked *bool `json:"blocked"`
	}
	if response.StatusCode != http.StatusOK ||
		json.NewDecoder(io.LimitReader(response.Body, 128<<10)).Decode(&result) != nil || result.Blocked == nil {
		log("warn", "Response contains no blocklist result")
		return "unavailable"
	}
	if *result.Blocked {
		return "listed"
	}
	return "not_listed"
}

func probeTransfer(ctx context.Context, client *http.Client, endpoint string, log availabilityLog) models.VPNTransferProbe {
	probe := models.VPNTransferProbe{State: models.ProbeUnavailable}
	if endpoint == "" {
		log("debug", "Download skipped: no address configured")
		return probe
	}
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		log("error", "Could not create HTTPS request")
		return probe
	}
	request.Header.Set("Accept-Encoding", "identity")
	response, err := client.Do(traceAvailabilityRequest(request, log, true))
	if err != nil {
		log("error", availabilityError(err))
		probe.State = models.ProbeUnreachable
		var networkError net.Error
		if errors.As(err, &networkError) && networkError.Timeout() {
			probe.State = models.ProbeTimeout
		}
		return probe
	}
	defer response.Body.Close()
	log("debug", fmt.Sprintf("HTTP %d; Content-Length: %d", response.StatusCode, response.ContentLength))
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
		log("debug", "Reading response: "+availabilityError(err))
	}
	return probe
}

func traceAvailabilityRequest(request *http.Request, log availabilityLog, throughTunnel bool) *http.Request {
	stage := func(name string, err error) {
		if err != nil {
			log("debug", name+": "+availabilityError(err))
		} else {
			log("debug", name+": succeeded")
		}
	}
	dnsStart, connectStart := "Resolving DNS using the system resolver", "Opening TCP connection using system routing"
	if throughTunnel {
		dnsStart, connectStart = "Resolving DNS through the tunnel", "Opening TCP connection through the tunnel"
	}
	trace := &httptrace.ClientTrace{
		DNSStart:          func(httptrace.DNSStartInfo) { log("debug", dnsStart) },
		DNSDone:           func(info httptrace.DNSDoneInfo) { stage("DNS", info.Err) },
		ConnectStart:      func(string, string) { log("debug", connectStart) },
		ConnectDone:       func(_, _ string, err error) { stage("TCP", err) },
		TLSHandshakeStart: func() { log("debug", "TLS handshake started") },
		TLSHandshakeDone:  func(_ tls.ConnectionState, err error) { stage("TLS", err) },
	}
	return request.WithContext(httptrace.WithClientTrace(request.Context(), trace))
}

func availabilityError(err error) string {
	// Transport errors often contain the full URL, IP addresses, or DNS server.
	var urlError *url.Error
	if errors.As(err, &urlError) {
		err = urlError.Err
	}
	var dnsError *net.DNSError
	var opError *net.OpError
	var networkError net.Error
	var errno syscall.Errno
	// Platform errors can opt in with a message built only from safe diagnostic values.
	var diagnostic interface{ AvailabilityDiagnostic() string }
	switch {
	case errors.Is(err, context.Canceled):
		return "Request cancelled"
	case errors.As(err, &diagnostic):
		if errors.Is(err, errAvailabilityBind) {
			return "Could not bind socket to the VPN tunnel: " + diagnostic.AvailabilityDiagnostic()
		}
		return diagnostic.AvailabilityDiagnostic()
	case errors.Is(err, errAvailabilityBind):
		return "Could not bind socket to the VPN tunnel"
	case errors.As(err, &dnsError):
		switch {
		case dnsError.IsTimeout:
			return "Tunnel DNS timed out"
		case dnsError.IsNotFound:
			return "Tunnel DNS returned no address"
		case dnsError.IsTemporary:
			return "Temporary tunnel DNS failure"
		default:
			return "Tunnel DNS lookup failed"
		}
	case errors.As(err, &networkError) && networkError.Timeout():
		return "Request timed out"
	case errors.As(err, &opError) && errors.As(err, &errno):
		return fmt.Sprintf("Network operation %s failed: %s (errno %d)", opError.Op, errno.Error(), int(errno))
	case errors.As(err, &opError):
		return fmt.Sprintf("Network operation %s failed (%T)", opError.Op, opError.Err)
	case errors.Is(err, io.ErrUnexpectedEOF):
		return "Response ended before the expected byte count"
	default:
		return fmt.Sprintf("Request failed (%T)", err)
	}
}
