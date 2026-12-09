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
	current, found, err := db.Routing()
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
	settings := Default()
	if raw != nil {
		var source struct {
			Version  int                       `json:"version"`
			Settings models.AppRoutingSettings `json:"settings"`
		}
		if json.Unmarshal(raw, &source) != nil || source.Version != 1 {
			return models.NewError("routing_migration", "Не удалось перенести правила в базу. Исходный JSON не изменён.")
		}
		settings, err = Normalize(source.Settings)
		if err != nil {
			return err
		}
	}
	return db.MigrateRouting(settings)
}
