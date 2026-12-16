package httpapi

import (
	"sync"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/journal"
	"tungo-app/vpn-backend/services/profiles"
	"tungo-app/vpn-backend/services/routing"
	"tungo-app/vpn-backend/services/settings"
	"tungo-app/vpn-backend/services/vpnconnection"
)

type Application struct {
	mu         sync.Mutex
	profiles   *profiles.Profiles
	journal    *journal.Journal
	settings   *settings.Settings
	connection *vpnconnection.VPNConnectionManager
	test       bool
	closing    bool
	closed     bool
	changed    chan struct{}
}

// NewApplication explicitly imports legacy data before constructing services.
// The caller owns the database lifetime.
func NewApplication(db *database.Database, runner vpnconnection.TunnelRunner, test bool) (*Application, error) {
	if err := profiles.MigrateJSON(db); err != nil {
		return nil, err
	}
	routingMigrationError := routing.MigrateJSON(db)
	profileService, err := profiles.New(db)
	if err != nil {
		return nil, err
	}
	logs, err := journal.New(db)
	if err != nil {
		return nil, err
	}
	if routingMigrationError != nil {
		logs.Append(journal.NewEntry("warn", "Не удалось перенести правила приложений в базу. Требуется явный сброс правил."))
	}
	preferences, err := settings.New(db)
	if err != nil {
		return nil, err
	}
	c := &Application{
		profiles: profileService, journal: logs, settings: preferences,
		test: test, changed: make(chan struct{}, 1),
	}
	c.connection = vpnconnection.NewManager(profileService, routing.New(db), logs, db, runner, c.notify, !test)
	entry := journal.NewEntry("info", "Бэкенд TunGo запущен")
	entry.Component = "BACKEND"
	logs.Append(entry)
	return c, nil
}

func (c *Application) Changes() <-chan struct{} { return c.changed }

func (c *Application) notify() {
	select {
	case c.changed <- struct{}{}:
	default:
	}
}

func (c *Application) View() models.AppView {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.viewLocked()
}

func (c *Application) viewLocked() models.AppView {
	revision, reset, failure := c.journal.Status()
	return models.AppView{
		Version: "0.3.18", Profiles: c.profiles.List(), Snapshot: c.connection.Snapshot(),
		JournalRevision: revision, JournalReset: reset, JournalError: failure,
		Routing: c.connection.RoutingView(), Settings: c.settings.Snapshot(),
	}
}

func (c *Application) Disconnect() {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.connection.Disconnect()
}

func (c *Application) Close() {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.closed {
		return
	}
	c.closed = true
	c.closing = true
	c.connection.Close()
	entry := journal.NewEntry("info", "Бэкенд TunGo остановлен")
	entry.Component = "BACKEND"
	c.journal.Append(entry)
}
