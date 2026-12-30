package vpnconnection

import (
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
)

// EnableRecovery is called once by the Android host before accepting commands.
func (s *VPNConnectionManager) EnableRecovery() {
	s.mu.Lock()
	defer s.mu.Unlock()
	if !s.recoveryEnabled {
		s.recoveryEnabled = true
		s.recoveryProfile = s.db.RecoveryProfileOnOpen()
	}
}

func (s *VPNConnectionManager) saveRequestLocked(profileID string) {
	if !s.recoveryEnabled || s.requestedProfile == profileID {
		return
	}
	if err := s.db.SaveVPNRequest(profileID); err != nil {
		s.journal.Append(journal.PlatformEntry("error", "RECOVERY", "Could not persist VPN recovery request"))
		return
	}
	s.requestedProfile = profileID
	message := "VPN recovery request cleared"
	if profileID != "" {
		message = "VPN recovery request saved"
	}
	s.logProfile("info", message, s.sessionName, s.snapshot.SessionID)
}

// Only an Android service restart may consume the pending profile. A manual
// command always supersedes recovery, even when it arrives before the restart.
func (s *VPNConnectionManager) RestoreInterrupted() bool {
	s.mu.Lock()
	defer s.changed()
	defer s.mu.Unlock()
	id := s.recoveryProfile
	s.recoveryProfile = ""
	if s.cancel != nil {
		s.journal.Append(journal.PlatformEntry("info", "RECOVERY", "VPN recovery skipped: session already active"))
		return true
	}
	if id == "" {
		s.journal.Append(journal.PlatformEntry("info", "RECOVERY", "VPN recovery skipped: no requested interrupted session"))
		return false
	}
	if err := s.connectLocked(id, models.Restarting); err != nil {
		s.journal.Append(journal.PlatformEntry("warn", "RECOVERY", "VPN recovery failed: could not start a new session"))
		return false
	}
	s.saveRequestLocked(id)
	s.logProfile("info", "VPN recovery started after Android service restart", s.sessionName, s.snapshot.SessionID)
	return true
}
