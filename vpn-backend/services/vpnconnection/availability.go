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
	"net/url"
	"sync"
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

type availabilityEndpoints struct {
	youtube, discord, lists string
}

type availabilityLog func(level, message string)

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

func (s *VPNConnectionManager) watchAvailability(ctx context.Context, config vpn.Configuration, sessionID string, refresh <-chan string) {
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
	client := availabilityHTTPClient()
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
		log("debug", fmt.Sprintf("HTTPS downloads: system routing, timeout %s, download limit %d bytes",
			availabilityTimeout, controlDownloadBytes))
		s.changed()
		report := checkAvailability(ctx, client, endpoints, log)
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

func availabilityHTTPClient() *http.Client {
	return &http.Client{
		Timeout: availabilityTimeout,
		Transport: &http.Transport{
			DisableKeepAlives: true,
		},
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
}

func checkAvailability(ctx context.Context, client *http.Client, endpoints availabilityEndpoints, log availabilityLog) models.VPNAvailability {
	report := models.VPNAvailability{}
	run := func(name, endpoint string) models.VPNTransferProbe {
		started := time.Now()
		trace := availabilityTrace(log, name)
		trace("debug", "Download probe started")
		probe := probeTransfer(ctx, client, endpoint, trace)
		level := "info"
		if probe.State != models.ProbeOK {
			level = "warn"
		}
		trace(level, fmt.Sprintf("Result: %s; received %d bytes, expected %d bytes; %s",
			probe.State, probe.ReceivedBytes, probe.ExpectedBytes, time.Since(started).Round(time.Millisecond)))
		return probe
	}
	var tasks sync.WaitGroup
	tasks.Go(func() {
		report.YouTube = run("YouTube", endpoints.youtube)
	})
	tasks.Go(func() {
		report.Discord = run("Discord", endpoints.discord)
	})
	if endpoints.lists != "" {
		tasks.Go(func() {
			trace := availabilityTrace(log, "Cheburcheck")
			trace("debug", "Blocklist check started using system routing")
			report.ListStatus = probeBlocklists(ctx, client, endpoints.lists, trace)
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
	response, err := client.Do(traceAvailabilityRequest(request, log))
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
	response, err := client.Do(traceAvailabilityRequest(request, log))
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

func traceAvailabilityRequest(request *http.Request, log availabilityLog) *http.Request {
	stage := func(name string, err error) {
		if err != nil {
			log("debug", name+": "+availabilityError(err))
		} else {
			log("debug", name+": succeeded")
		}
	}
	trace := &httptrace.ClientTrace{
		DNSStart:          func(httptrace.DNSStartInfo) { log("debug", "Resolving DNS") },
		DNSDone:           func(info httptrace.DNSDoneInfo) { stage("DNS", info.Err) },
		ConnectStart:      func(string, string) { log("debug", "Opening TCP connection") },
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
	switch {
	case errors.Is(err, context.Canceled):
		return "Request cancelled"
	case errors.As(err, &dnsError):
		switch {
		case dnsError.IsTimeout:
			return "DNS timed out"
		case dnsError.IsNotFound:
			return "DNS returned no address"
		case dnsError.IsTemporary:
			return "Temporary DNS failure"
		default:
			return "DNS lookup failed"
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
