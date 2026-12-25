package profiles

import (
	"encoding/json"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/models"
)

// MigrateJSON is a one-time startup operation. Profiles itself reads and writes
// only SQLite, regardless of whether the original JSON still exists.
func MigrateJSON(db *database.Database) error {
	done, err := db.MigrationDone("profiles_json")
	if err != nil || done {
		return err
	}
	raw, err := db.ReadMigrationInput("profiles.json", 64*1024*1024)
	if err != nil {
		return err
	}
	var file struct {
		Version  int `json:"version"`
		Profiles []struct {
			Info   models.VPNProfileSummary `json:"info"`
			Config json.RawMessage          `json:"configuration"`
		} `json:"profiles"`
	}
	if raw != nil && (json.Unmarshal(raw, &file) != nil || file.Version != 1) {
		return models.NewError("storage_corrupt", "could not decode legacy profiles; original JSON unchanged")
	}
	ids := map[string]bool{}
	items := []models.VPNProfile{}
	for _, source := range file.Profiles {
		if source.Info.ID == "" || ids[source.Info.ID] {
			return models.NewError("storage_corrupt", "invalid legacy profile IDs")
		}
		ids[source.Info.ID] = true
		config, err := Decode(source.Config)
		if err != nil {
			// No usable key pair. Keep each entry distinct until it is replaced.
			items = append(items, models.VPNProfile{Summary: source.Info, Configuration: append([]byte{}, source.Config...), Identity: []byte("invalid:" + source.Info.ID)})
			continue
		}
		items = append(items, storedProfile(profileInfo(source.Info.ID, source.Info.Name, config), source.Config, config))
	}
	return db.MigrateProfiles(items)
}
