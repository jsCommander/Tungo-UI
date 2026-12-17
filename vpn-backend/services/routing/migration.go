package routing

import (
	"encoding/json"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/models"
)

func MigrateJSON(db *database.Database) error {
	done, err := db.MigrationDone("routing_json")
	if err != nil || done {
		return err
	}
	settings := Default()
	current, found, err := db.Routing(models.AppRoutingSettings{IPRoutePreset: settings.IPRoutePreset})
	if err != nil {
		return err
	}
	if found {
		return db.MigrateRouting(current)
	}
	raw, err := db.ReadMigrationInput("routing.json", 256*1024)
	if err != nil {
		return err
	}
	if raw != nil {
		var source struct {
			Version  int                       `json:"version"`
			Settings models.AppRoutingSettings `json:"settings"`
		}
		source.Settings.IPRoutePreset = settings.IPRoutePreset
		if json.Unmarshal(raw, &source) != nil || source.Version != 1 {
			return models.NewError("routing_migration", "invalid legacy routing rules; original JSON unchanged")
		}
		if err := Validate(source.Settings); err != nil {
			return err
		}
		settings = source.Settings
	}
	return db.MigrateRouting(settings)
}
