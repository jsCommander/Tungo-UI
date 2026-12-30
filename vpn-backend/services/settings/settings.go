// Package settings owns application preferences, defaults and validation.
package settings

import (
	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/models"
)

type Settings struct {
	db *database.Database
}

func Default() models.AppSettings {
	return models.AppSettings{ThemeMode: "system", UIScale: 1}
}

func New(db *database.Database) (*Settings, error) {
	s := &Settings{db: db}
	_, err := s.Load()
	return s, err
}

func (s *Settings) Load() (models.AppSettings, error) {
	current, _, err := s.db.Settings(Default())
	if err != nil {
		return models.AppSettings{}, err
	}
	if !valid(current) {
		return models.AppSettings{}, models.NewError("storage", "could not load app settings")
	}
	return current, nil
}

func (s *Settings) Save(next models.AppSettings) (models.AppSettings, error) {
	if !valid(next) || next.Revision == 1<<53-1 {
		return models.AppSettings{}, models.NewError("settings_invalid", "invalid app settings")
	}
	return s.db.SaveSettings(next)
}

func valid(value models.AppSettings) bool {
	validTheme := value.ThemeMode == "system" || value.ThemeMode == "light" || value.ThemeMode == "dark"
	validScale := value.UIScale == 1 || value.UIScale == 1.25 || value.UIScale == 1.5
	return validTheme && validScale && len(value.SelectedProfileID) <= 128 && value.Revision <= 1<<53-1
}
