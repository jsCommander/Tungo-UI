// Package settings owns application preferences, defaults and validation.
package settings

import (
	"sync"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/models"
)

type Settings struct {
	mu      sync.Mutex
	db      *database.Database
	current models.AppSettings
}

func Default() models.AppSettings {
	return models.AppSettings{ThemeMode: "system", UIScale: 1}
}

func New(db *database.Database) (*Settings, error) {
	current, found, err := db.Settings()
	if err != nil {
		return nil, err
	}
	if !found {
		current = Default()
	} else if !valid(current) {
		return nil, models.NewError("storage", "Не удалось прочитать или сохранить данные приложения.")
	}
	return &Settings{db: db, current: current}, nil
}

func (s *Settings) Snapshot() models.AppSettings {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.current
}

func (s *Settings) Save(next models.AppSettings) (models.AppSettings, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if !valid(next) || next.Revision == 1<<53-1 {
		return s.current, models.NewError("settings_invalid", "Недопустимые настройки приложения.")
	}
	saved, err := s.db.SaveSettings(next)
	if err != nil {
		return s.current, err
	}
	s.current = saved
	return saved, nil
}

func valid(value models.AppSettings) bool {
	validTheme := value.ThemeMode == "system" || value.ThemeMode == "light" || value.ThemeMode == "dark"
	validScale := value.UIScale == 1 || value.UIScale == 1.25 || value.UIScale == 1.5
	return validTheme && validScale && len(value.SelectedProfileID) <= 128 && value.Revision <= 1<<53-1
}
