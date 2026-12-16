package routing

import (
	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/models"
)

// Rules is accessed under the VPN connection manager's lock.
type Rules struct {
	db        *database.Database
	settings  models.AppRoutingSettings
	loadError error
}

func New(db *database.Database) *Rules {
	r := &Rules{db: db, settings: Default()}
	value, found, err := db.Routing(models.AppRoutingSettings{IPRoutePreset: r.settings.IPRoutePreset})
	if err != nil {
		r.loadError = err
		return r
	}
	if found {
		r.settings, r.loadError = Normalize(value)
		return r
	}
	r.loadError = models.NewError("routing_migration", "Правила не перенесены в базу. Сбросьте их явно; профили сохранены.")
	return r
}

func (r *Rules) Settings() models.AppRoutingSettings { return Clone(r.settings) }
func (r *Rules) Failure() error                      { return r.loadError }

func (r *Rules) Save(settings models.AppRoutingSettings) error {
	if err := r.db.SaveRouting(settings); err != nil {
		return err
	}
	r.settings = Clone(settings)
	r.loadError = nil
	return nil
}
