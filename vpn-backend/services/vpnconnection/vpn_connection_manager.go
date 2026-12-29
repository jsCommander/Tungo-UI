// Package vpnconnection manages the lifecycle of the application's VPN connection.
package vpnconnection

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"slices"
	"sync"
	"time"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
	"tungo-app/vpn-backend/services/profiles"
	"tungo-app/vpn-backend/services/routing"
	"tungo-app/vpn-backend/utils"
	"tungo/vpn"
)

// Run must not return before network cleanup finishes.
type TunnelRunner interface {
	Run(context.Context, vpn.Configuration, func(models.VPNConnectionSnapshot)) error
}

type sessionLifecycle interface{ SetActive(bool) }
type sessionStateObserver interface{ SetState(string) }

type VPNConnectionManager struct {
	mu                  sync.Mutex
	profiles            *profiles.Profiles
	routes              *routing.Rules
	journal             *journal.Journal
	db                  *database.Database
	session             TunnelRunner
	snapshot            models.VPNConnectionSnapshot
	lastStats           models.VPNConnectionStats
	lastStatsAt         time.Time
	cancel              context.CancelFunc
	done                chan struct{}
	changed             func()
	routingSession      models.AppRoutingSettings
	routingApplied      uint64
	routingRestart      string
	enableAvailability  bool
	refreshAvailability chan string
	recoveryEnabled     bool
	recoveryProfile     string
	requestedProfile    string
}

func NewManager(p *profiles.Profiles, routes *routing.Rules, logs *journal.Journal, db *database.Database, session TunnelRunner, changed func(), enableAvailability bool) *VPNConnectionManager {
	return &VPNConnectionManager{
		profiles: p, routes: routes, journal: logs, db: db, session: session, changed: changed,
		enableAvailability: enableAvailability,
		snapshot:           models.VPNConnectionSnapshot{State: models.Disconnected, Addresses: []string{}},
	}
}

func (s *VPNConnectionManager) Snapshot() models.VPNConnectionSnapshot {
	s.mu.Lock()
	defer s.mu.Unlock()
	result := s.snapshot
	result.Addresses = append([]string{}, result.Addresses...)
	if result.Error != nil {
		copy := *result.Error
		result.Error = &copy
	}
	if result.Availability != nil {
		copy := *result.Availability
		result.Availability = &copy
	}
	return result
}

func (s *VPNConnectionManager) ProfileInUse(id string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.cancel != nil && s.snapshot.ProfileID == id
}

// History is not evidence that a tunnel is currently running.
func (s *VPNConnectionManager) History(limit int) ([]models.VPNSessionRecord, error) {
	if limit == 0 {
		limit = 100
	}
	return s.db.Sessions(limit)
}

func (s *VPNConnectionManager) Connect(id string) error {
	s.mu.Lock()
	s.recoveryProfile = ""
	err := s.connectLocked(id, models.Connecting)
	s.mu.Unlock()
	s.changed()
	return err
}

func (s *VPNConnectionManager) connectLocked(id string, initialState models.VPNConnectionState) error {
	if s.cancel != nil {
		return models.NewError("busy", "a VPN connection is already in progress")
	}
	if previous := s.snapshot.Error; previous != nil && (previous.Code == "cleanup" || previous.Code == "cleanup_timeout" || previous.Code == "helper_lost") {
		return models.NewError("cleanup_required", "previous VPN session did not confirm cleanup")
	}
	config, err := s.profiles.Configuration(id)
	if err != nil {
		return err
	}
	selection := s.routes.Settings()
	if err := s.routes.Failure(); err != nil {
		if s.routingSupported() {
			return err
		}
		selection.IPRoutePreset = false
	}
	if selection.IPRoutePreset {
		routing.ApplyIPRoutePreset(&config)
	}
	var random [16]byte
	if _, err := rand.Read(random[:]); err != nil {
		return models.NewError("internal", "could not start VPN session")
	}
	sessionID := hex.EncodeToString(random[:])
	record := models.VPNSessionRecord{ID: sessionID, ProfileID: id, ProfileName: s.profileName(id),
		StartedAt: utils.UTCTimestamp(time.Now()), State: models.Connecting}
	if err := s.db.SaveSession(record); err != nil {
		return err
	}
	if settings, err := config.ActiveSettings(); err == nil {
		server := settings.Server
		s.journal.SetVPNServer(server.Domain, server.IPv4, server.IPv6)
	}
	ctx, cancel := context.WithCancel(context.Background())
	ctx = context.WithValue(ctx, routingContextKey{}, selection)
	s.routingSession, s.routingApplied = selection, 0
	ctx = journal.WithSessionLogs(ctx, func(entry models.JournalEntry) {
		entry.ProfileName, entry.SessionID = record.ProfileName, sessionID
		s.journal.Append(entry)
		s.changed()
	})
	s.cancel, s.done = cancel, make(chan struct{})
	done := s.done
	s.setSnapshot(models.VPNConnectionSnapshot{State: initialState, ProfileID: id, SessionID: sessionID, Addresses: []string{}})
	s.logProfile("info", "Connect requested; waiting for the network process · version="+ServiceVersion, id, sessionID)
	if platform, ok := s.session.(sessionLifecycle); ok {
		platform.SetActive(true)
	}
	go func() {
		var stopAvailability context.CancelFunc
		var availabilityTasks sync.WaitGroup
		var totals models.VPNConnectionStats
		update := func(snapshot models.VPNConnectionSnapshot) {
			s.mu.Lock()
			if ctx.Err() == nil {
				snapshot.Stats.RXBytes += totals.RXBytes
				snapshot.Stats.TXBytes += totals.TXBytes
				snapshot.Stats.Elapsed += totals.Elapsed
				if snapshot.State == models.Connected {
					s.routingApplied = selection.Revision
					if s.snapshot.State != models.Connected {
						s.saveRequestLocked(id)
					}
				}
				snapshot.ProfileID, snapshot.SessionID = id, sessionID
				snapshot.Stats.Interruptions = s.snapshot.Stats.Interruptions
				if s.snapshot.State == models.Connected && snapshot.State == models.Reconnecting {
					snapshot.Stats.Interruptions++
				}
				if s.snapshot.State == models.Restarting && (snapshot.State == models.Connecting || snapshot.State == models.Reconnecting) {
					snapshot.State = models.Restarting
				}
				sameTunnel := snapshot.State == models.Connected && s.snapshot.State == models.Connected &&
					slices.Equal(snapshot.Addresses, s.snapshot.Addresses)
				if sameTunnel {
					snapshot.Availability = s.snapshot.Availability
				} else if stopAvailability != nil {
					stopAvailability()
					stopAvailability = nil
					s.refreshAvailability = nil
				}
				if s.enableAvailability && snapshot.State == models.Connected && stopAvailability == nil {
					probeCtx, stop := context.WithCancel(ctx)
					stopAvailability = stop
					refresh := make(chan string, 1)
					s.refreshAvailability = refresh
					availabilityTasks.Go(func() {
						s.watchAvailability(probeCtx, config, sessionID, refresh)
					})
				}
				if snapshot.State != s.snapshot.State {
					s.logProfile("info", stateMessage(snapshot.State), id, sessionID)
				}
				s.setSnapshot(snapshot)
			}
			s.mu.Unlock()
			s.changed()
		}
		defer cancel()
		var platform platformEvents
		if monitor, ok := s.session.(platformMonitor); ok {
			platform.log = func(level, message string) {
				entry := journal.PlatformEntry(level, "PLATFORM", message)
				entry.SessionID, entry.ProfileName = sessionID, record.ProfileName
				s.journal.Append(entry)
				s.changed()
			}
			platform.events = monitor.WatchPlatformEvents(ctx)
			select {
			case next, open := <-platform.events:
				platform.receive(next, open)
			case <-ctx.Done():
			}
		}
		var err error
		var delay time.Duration
		established := false
		attemptState := initialState
		publishWaitingState := func() {
			state := platform.waitingState(attemptState)
			s.mu.Lock()
			changed := ctx.Err() == nil && s.snapshot.State != state
			if changed {
				s.setState(state)
			}
			s.mu.Unlock()
			if changed {
				s.changed()
			}
		}
		for attempt := 1; ; attempt++ {
			if !platform.wait(ctx, delay, publishWaitingState) {
				s.mu.Lock()
				err = nil
				break
			}
			var interrupted bool
			s.logProfile("info", fmt.Sprintf("VPN connection attempt started · attempt=%d · state=%s", attempt, attemptState), id, sessionID)
			err, interrupted = platform.run(ctx, attempt, s.session, config, update)
			if stopAvailability != nil {
				stopAvailability()
				stopAvailability = nil
			}
			availabilityTasks.Wait()
			s.mu.Lock()
			s.refreshAvailability = nil
			failure, known := errors.AsType[*models.AppError](err)
			if err != nil && (!known || (failure.Code != "connection" && failure.Code != "connection_timeout")) {
				break
			}
			if ctx.Err() != nil {
				err = nil // Disconnect or routing replacement won during cleanup.
				break
			}
			if s.snapshot.State == models.Connected || s.snapshot.State == models.Reconnecting {
				established = true
				delay = 0
			}
			established = established || s.requestedProfile == id
			if !interrupted && (err == nil || !established) {
				break
			}
			if interrupted {
				delay = 0
				s.logProfile("info", fmt.Sprintf("VPN attempt stopped by platform event · attempt=%d · next_state=%s", attempt, platform.waitingState(models.Restarting)), id, sessionID)
			} else {
				delay = min(30*time.Second, max(500*time.Millisecond, delay*2))
				if failure.Code == "connection_timeout" {
					delay = 0 // The attempt already waited 45 seconds.
				}
				s.logProfile("warn", fmt.Sprintf("VPN transport interrupted; retry scheduled · attempt=%d · delay_ms=%d · reason=%s", attempt, delay.Milliseconds(), failure.Code), id, sessionID)
			}
			totals = s.snapshot.Stats
			if s.snapshot.State == models.Connected {
				totals.Interruptions++
			}
			totals.RXRate, totals.TXRate = 0, 0
			attemptState = models.Restarting
			s.setSnapshot(models.VPNConnectionSnapshot{
				State: platform.waitingState(attemptState), ProfileID: id, SessionID: sessionID,
				Addresses: []string{}, Stats: totals,
			})
			s.mu.Unlock()
			s.changed()
			if ctx.Err() != nil {
				s.mu.Lock()
				err = nil
				break
			}
		}
		snapshot := s.snapshot
		if ctx.Err() == nil && snapshot.State == models.Connected {
			snapshot.Stats.Interruptions++
		}
		snapshot.State, snapshot.ProfileID = models.Disconnected, ""
		snapshot.Addresses = []string{}
		snapshot.Availability = nil
		snapshot.Stats.RXRate, snapshot.Stats.TXRate = 0, 0
		if err != nil {
			var safe *models.AppError
			if !errors.As(err, &safe) {
				safe = models.NewError("session_failure", "VPN session failed")
			}
			snapshot.State, snapshot.Error = models.ConnectionError, safe
			s.logProfile("error", fmt.Sprintf("%s · code: %s", safe.Message, models.PublicErrorCode(safe.Code)), id, sessionID)
		} else {
			snapshot.Error = nil
			s.logProfile("info", "VPN disconnected; network resources released", id, sessionID)
		}
		record.EndedAt = utils.UTCTimestamp(time.Now())
		record.State, record.Stats, record.Error = snapshot.State, snapshot.Stats, snapshot.Error
		if saveErr := s.db.SaveSession(record); saveErr != nil {
			s.journal.Append(journal.NewEntry("error", "Could not save VPN session result"))
		}
		s.journal.SetVPNServer()
		s.cancel = nil
		s.routingApplied, s.routingSession = 0, models.AppRoutingSettings{}
		restart := s.routingRestart
		s.routingRestart = ""
		// Cleanup and replacement creation share the lock. Explicit disconnect
		// can cancel restart intent; no second tunnel may precede cleanup.
		if restart != "" && err == nil {
			s.logStats(snapshot, true)
			if restartErr := s.connectLocked(restart, models.Restarting); restartErr != nil {
				var safe *models.AppError
				if !errors.As(restartErr, &safe) {
					safe = models.NewError("session_failure", "VPN tunnel restart failed")
				}
				snapshot.State, snapshot.Error = models.ConnectionError, safe
				s.setSnapshot(snapshot)
				s.logProfile("error", fmt.Sprintf("%s · code: %s", safe.Message, models.PublicErrorCode(safe.Code)), restart, sessionID)
			}
		} else {
			s.setSnapshot(snapshot)
		}
		if s.cancel == nil {
			s.saveRequestLocked("")
			if platform, ok := s.session.(sessionLifecycle); ok {
				platform.SetActive(false)
			}
		}
		close(done)
		s.mu.Unlock()
		s.changed()
	}()
	return nil
}

func (s *VPNConnectionManager) Disconnect() {
	s.mu.Lock()
	s.recoveryProfile = ""
	s.saveRequestLocked("")
	s.routingRestart = ""
	if s.cancel != nil && s.snapshot.State != models.Disconnecting {
		s.logProfile("info", "Disconnect requested; waiting for network cleanup", s.snapshot.ProfileID, s.snapshot.SessionID)
		s.setState(models.Disconnecting)
		s.cancel()
	}
	s.mu.Unlock()
	s.changed()
}

func (s *VPNConnectionManager) Close() {
	s.Disconnect()
	s.mu.Lock()
	done := s.done
	s.mu.Unlock()
	if done != nil {
		<-done
	}
}

func (s *VPNConnectionManager) setSnapshot(snapshot models.VPNConnectionSnapshot) {
	previous := s.snapshot
	s.snapshot = snapshot
	if previous.State != snapshot.State {
		if platform, ok := s.session.(sessionStateObserver); ok {
			platform.SetState(string(snapshot.State))
		}
		entry := journal.PlatformEntry("debug", "STATUS", fmt.Sprintf("VPN state: %s → %s", previous.State, snapshot.State))
		entry.SessionID = snapshot.SessionID
		profileID := snapshot.ProfileID
		if profileID == "" {
			profileID = previous.ProfileID
		}
		entry.ProfileName = s.profileName(profileID)
		s.journal.Append(entry)
	}
	if previous.SessionID != snapshot.SessionID {
		s.lastStats, s.lastStatsAt = models.VPNConnectionStats{}, time.Time{}
	}
	finished := previous.State != snapshot.State && (snapshot.State == models.Disconnected || snapshot.State == models.ConnectionError)
	s.logStats(snapshot, finished)
}

func (s *VPNConnectionManager) logStats(snapshot models.VPNConnectionSnapshot, finished bool) {
	stats := snapshot.Stats
	now := time.Now()
	if snapshot.SessionID == "" || stats == s.lastStats || (!finished && now.Sub(s.lastStatsAt) < time.Second) {
		return
	}
	s.lastStats, s.lastStatsAt = stats, now
	entry := journal.NewEntry("debug", fmt.Sprintf("VPN stats: RX %d B (%d B/s), TX %d B (%d B/s), elapsed %.1f s",
		stats.RXBytes, stats.RXRate, stats.TXBytes, stats.TXRate, stats.Elapsed))
	entry.Component, entry.SessionID = "STATS", snapshot.SessionID
	s.journal.Append(entry)
}

func (s *VPNConnectionManager) setState(state models.VPNConnectionState) {
	snapshot := s.snapshot
	snapshot.State = state
	if state != models.Connected {
		snapshot.Availability = nil
	}
	s.setSnapshot(snapshot)
}

func (s *VPNConnectionManager) profileName(id string) string {
	for _, p := range s.profiles.List() {
		if p.ID == id {
			return p.Name
		}
	}
	return ""
}

func (s *VPNConnectionManager) logProfile(level, message, id, session string) {
	entry := journal.PlatformEntry(level, "VPN", message)
	entry.ProfileName, entry.SessionID = s.profileName(id), session
	s.journal.Append(entry)
}

func stateMessage(state models.VPNConnectionState) string {
	switch state {
	case models.Connected:
		return "VPN connected"
	case models.Reconnecting:
		return "VPN core reconnecting within the session"
	default:
		return "Connecting"
	}
}
