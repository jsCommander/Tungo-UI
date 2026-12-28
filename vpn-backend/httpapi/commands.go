package httpapi

import (
	"errors"

	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
)

// Arguments describes application commands, independently of their transport.
type Arguments struct {
	ExplicitExit bool                       `json:"-"`
	ProfileID    string                     `json:"profile_id"`
	Name         string                     `json:"name"`
	Content      string                     `json:"content"`
	Routing      *models.AppRoutingSettings `json:"routing"`
	ResetRouting bool                       `json:"reset_routing"`
	Events       []models.ClientEvent       `json:"events"`
	Query        models.JournalQuery        `json:"query"`
	Settings     *models.AppSettings        `json:"settings"`
	Limit        int                        `json:"limit"`
	RequestID    string                     `json:"request_id"`
}

type Result struct {
	Status   string
	Value    any
	Shutdown bool
}

// Execute serializes requests from the HTTP routes. Services own validation and
// persistence; the API coordinates their calls and returns safe public results.
func (c *Application) Execute(command string, args Arguments) Result {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.closing {
		return failed(models.NewError("closing", "VPN backend is shutting down"))
	}
	// A rejected batch can still have committed earlier events. Adapters must
	// observe confirmed state after failures as well as successful commands.
	defer c.notify()
	result := Result{Status: "ok", Value: struct{}{}}
	var err error
	switch command {
	case "get_view":
		result.Value = c.viewLocked()
	case "import_profile":
		var profile models.VPNProfileSummary
		profile, err = c.profiles.Import(args.Name, []byte(args.Content))
		if err == nil {
			entry := journal.NewEntry("info", "Profile added")
			entry.Component = "PROFILES"
			entry.ProfileName = profile.Name
			c.journal.Append(entry)
		}
		result.Value = struct {
			ProfileID string `json:"profile_id"`
		}{profile.ID}
	case "update_profile":
		if c.connection.ProfileInUse(args.ProfileID) {
			err = models.NewError("busy", "cannot change an active profile")
			break
		}
		var profile models.VPNProfileSummary
		profile, err = c.profiles.Update(args.ProfileID, args.Name, []byte(args.Content))
		if err == nil {
			entry := journal.NewEntry("info", "Profile updated")
			entry.Component = "PROFILES"
			entry.ProfileName = profile.Name
			c.journal.Append(entry)
		}
	case "delete_profile":
		if c.connection.ProfileInUse(args.ProfileID) {
			err = models.NewError("busy", "cannot delete an active profile")
			break
		}
		name := ""
		for _, profile := range c.profiles.List() {
			if profile.ID == args.ProfileID {
				name = profile.Name
			}
		}
		err = c.profiles.Delete(args.ProfileID)
		if err == nil {
			entry := journal.NewEntry("info", "Profile deleted")
			entry.Component = "PROFILES"
			entry.ProfileName = name
			c.journal.Append(entry)
		}
	case "connect":
		if c.test {
			err = models.NewError("test_profile", "real VPN is disabled in the test profile")
		} else {
			err = c.connection.Connect(args.ProfileID)
			result.Status = "accepted"
		}
	case "disconnect":
		if state := c.connection.Snapshot().State; state != models.Disconnected && state != models.ConnectionError {
			result.Status = "accepted"
		}
		c.connection.Disconnect()
	case "refresh_availability":
		err = c.connection.RefreshAvailability(args.RequestID)
		if err != nil {
			entry := journal.NewEntry("warn", "Diagnostic probes not started: "+err.Error())
			entry.Component = "DIAGNOSTICS"
			c.journal.Append(entry)
		}
		result.Status = "accepted"
	case "clear_journal":
		c.sender.Stop()
		err = c.journal.Clear()
		c.sender.Start()
	case "query_journal":
		result.Value, err = c.journal.Query(args.Query)
	case "record_events":
		err = c.journal.RecordClientEvents(args.Events)
	case "get_sessions":
		var records []models.VPNSessionRecord
		records, err = c.connection.History(args.Limit)
		if err == nil {
			history := make([]models.VPNSessionView, 0, len(records))
			for _, record := range records {
				code := record.Error.CodeOnly()
				record.Error = nil
				history = append(history, models.VPNSessionView{VPNSessionRecord: record, Error: code})
			}
			result.Value = history
		}
	case "set_settings":
		if args.Settings == nil {
			err = models.NewError("settings_invalid", "application settings missing")
		} else {
			if enabled := args.Settings.ErrorTelemetryEnabled; enabled != nil && *enabled != c.settings.Snapshot().TelemetryEnabled() {
				c.sender.Stop()
			}
			result.Value, err = c.settings.Save(*args.Settings)
			c.sender.Start()
			if err == nil {
				entry := journal.NewEntry("info", "Application settings saved")
				entry.Component = "SETTINGS"
				c.journal.Append(entry)
			}
		}
	case "set_routing":
		if args.Routing == nil {
			err = models.NewError("routing_invalid", "routing settings missing")
		} else {
			err = c.connection.SaveRouting(*args.Routing, args.ResetRouting)
		}
		if err == nil {
			result.Value = c.viewLocked()
		}
	case "apply_routing":
		if c.test {
			err = models.NewError("test_profile", "real VPN is disabled in the test profile")
		} else {
			err = c.connection.Reconnect()
			result.Status = "accepted"
		}
	case "shutdown":
		c.closing = true
		c.connection.Close()
		if stopped := c.connection.Snapshot().Error; stopped != nil &&
			(stopped.Code == "cleanup" || stopped.Code == "cleanup_timeout" || stopped.Code == "helper_lost") {
			// The runner has returned. Exiting cannot confirm network cleanup.
			if args.ExplicitExit && stopped.Code == "helper_lost" {
				return Result{Status: "failed", Value: stopped, Shutdown: true}
			}
			err = stopped
			c.closing = false
		}
		result.Shutdown = err == nil
	default:
		err = models.NewError("command", "unknown VPN command")
	}
	if err != nil {
		return failed(err)
	}
	return result
}

func failed(err error) Result {
	var safe *models.AppError
	if !errors.As(err, &safe) {
		safe = models.NewError("internal", "operation failed")
	}
	return Result{Status: "failed", Value: safe}
}
