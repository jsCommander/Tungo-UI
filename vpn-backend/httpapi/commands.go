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

func (c *Application) Execute(command string, args Arguments) Result {
	if command == "shutdown" {
		return c.requestShutdown(args.ExplicitExit)
	}
	if !c.begin() {
		return failed(models.NewError("closing", "VPN backend is shutting down"))
	}
	defer c.end()
	// A rejected batch can still have committed earlier events. Adapters must
	// observe confirmed state after failures as well as successful commands.
	defer c.notify()
	result := Result{Status: "ok", Value: struct{}{}}
	var err error
	switch command {
	case "get_view":
		result.Value, err = c.View()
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
		var profile models.VPNProfileSummary
		profile, err = c.profiles.Update(args.ProfileID, args.Name, []byte(args.Content))
		if err == nil {
			entry := journal.NewEntry("info", "Profile updated")
			entry.Component = "PROFILES"
			entry.ProfileName = profile.Name
			c.journal.Append(entry)
		}
	case "delete_profile":
		var name string
		name, err = c.profiles.Delete(args.ProfileID)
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
		err = c.sender.Paused(c.journal.Clear)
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
			save := func() error {
				var saveErr error
				result.Value, saveErr = c.settings.Save(*args.Settings)
				return saveErr
			}
			if enabled := args.Settings.ErrorTelemetryEnabled; enabled != nil && c.sender != nil {
				current, loadErr := c.settings.Load()
				if loadErr != nil {
					err = loadErr
				} else if current.Revision != args.Settings.Revision {
					err = models.NewError("settings_conflict", "app settings revision does not match")
				} else if *enabled != current.TelemetryEnabled() {
					err = c.sender.Paused(save)
				} else {
					err = save()
				}
			} else {
				err = save()
			}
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
	case "apply_routing":
		if c.test {
			err = models.NewError("test_profile", "real VPN is disabled in the test profile")
		} else {
			err = c.connection.Reconnect()
			result.Status = "accepted"
		}
	default:
		err = models.NewError("command", "unknown VPN command")
	}
	if err != nil {
		return failed(err)
	}
	return result
}

func (c *Application) requestShutdown(explicit bool) Result {
	c.shutdown.Lock()
	defer c.shutdown.Unlock()
	if c.active.Load() < 0 {
		return failed(models.NewError("closing", "VPN backend is shutting down"))
	}
	c.drain()
	c.connection.Close()
	if stopped := c.connection.Snapshot().Error; stopped != nil &&
		(stopped.Code == "cleanup" || stopped.Code == "cleanup_timeout" || stopped.Code == "helper_lost") {
		if explicit && stopped.Code == "helper_lost" {
			return Result{Status: "failed", Value: stopped, Shutdown: true}
		}
		c.drained = make(chan struct{})
		c.active.Store(0)
		return failed(stopped)
	}
	return Result{Status: "ok", Value: struct{}{}, Shutdown: true}
}

func failed(err error) Result {
	var safe *models.AppError
	if !errors.As(err, &safe) {
		safe = models.NewError("internal", "operation failed")
	}
	return Result{Status: "failed", Value: safe}
}
