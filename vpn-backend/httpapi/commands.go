package httpapi

import (
	"errors"

	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
)

// Arguments describes application commands, independently of their transport.
type Arguments struct {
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
		return failed(models.NewError("closing", "Управление VPN завершает работу."))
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
			entry := journal.NewEntry("info", "Профиль добавлен")
			entry.Component = "PROFILES"
			entry.ProfileName = profile.Name
			c.journal.Append(entry)
		}
		result.Value = struct {
			ProfileID string `json:"profile_id"`
		}{profile.ID}
	case "update_profile":
		if c.connection.ProfileInUse(args.ProfileID) {
			err = models.NewError("busy", "Сначала отключите этот профиль.")
			break
		}
		var profile models.VPNProfileSummary
		profile, err = c.profiles.Update(args.ProfileID, args.Name, []byte(args.Content))
		if err == nil {
			entry := journal.NewEntry("info", "Профиль изменён")
			entry.Component = "PROFILES"
			entry.ProfileName = profile.Name
			c.journal.Append(entry)
		}
	case "delete_profile":
		if c.connection.ProfileInUse(args.ProfileID) {
			err = models.NewError("busy", "Сначала отключите этот профиль.")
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
			entry := journal.NewEntry("info", "Профиль удалён")
			entry.Component = "PROFILES"
			entry.ProfileName = name
			c.journal.Append(entry)
		}
	case "connect":
		if c.test {
			err = models.NewError("test_profile", "Реальный VPN отключён в тестовом профиле.")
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
			entry := journal.NewEntry("warn", "Тесты диагностики не запущены: "+err.Error())
			entry.Component = "DIAGNOSTICS"
			c.journal.Append(entry)
		}
		result.Status = "accepted"
	case "clear_journal":
		err = c.journal.Clear()
	case "query_journal":
		result.Value, err = c.journal.Query(args.Query)
	case "record_events":
		err = c.journal.RecordClientEvents(args.Events)
	case "get_sessions":
		result.Value, err = c.connection.History(args.Limit)
	case "set_settings":
		if args.Settings == nil {
			err = models.NewError("settings_invalid", "Не переданы настройки приложения.")
		} else {
			result.Value, err = c.settings.Save(*args.Settings)
			if err == nil {
				entry := journal.NewEntry("info", "Настройки приложения сохранены")
				entry.Component = "SETTINGS"
				c.journal.Append(entry)
			}
		}
	case "set_routing":
		if args.Routing == nil {
			err = models.NewError("routing_invalid", "Не переданы настройки маршрутизации.")
		} else {
			err = c.connection.SaveRouting(*args.Routing, args.ResetRouting)
		}
		if err == nil {
			result.Value = c.viewLocked()
		}
	case "apply_routing":
		if c.test {
			err = models.NewError("test_profile", "Реальный VPN отключён в тестовом профиле.")
		} else {
			err = c.connection.Reconnect()
			result.Status = "accepted"
		}
	case "shutdown":
		c.closing = true
		c.connection.Close()
		if stopped := c.connection.Snapshot().Error; stopped != nil &&
			(stopped.Code == "cleanup" || stopped.Code == "cleanup_timeout" || stopped.Code == "helper_lost") {
			err = stopped
			c.closing = false
		}
		result.Shutdown = err == nil
	default:
		err = models.NewError("command", "Неизвестная команда управления VPN.")
	}
	if err != nil {
		return failed(err)
	}
	return result
}

func failed(err error) Result {
	var safe *models.AppError
	if !errors.As(err, &safe) {
		safe = models.NewError("internal", "Операция не выполнена.")
	}
	return Result{Status: "failed", Value: safe}
}
