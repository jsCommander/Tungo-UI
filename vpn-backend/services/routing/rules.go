package routing

import (
	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/models"
)

type Rules struct {
	db *database.Database
}

func New(db *database.Database) *Rules {
	return &Rules{db: db}
}

func (r *Rules) Load() (models.AppRoutingSettings, error) {
	value, found, err := r.db.Routing(models.AppRoutingSettings{IPRoutePreset: Default().IPRoutePreset})
	if err != nil {
		return Default(), err
	}
	if found {
		return value, Validate(value)
	}
	return Default(), models.NewError("routing_migration", "legacy routing rules were not migrated")
}

func (r *Rules) Save(settings models.AppRoutingSettings) error {
	return r.db.SaveRouting(settings)
}
