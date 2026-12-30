package settings_test

import (
	"strings"
	"testing"

	"tungo-app/vpn-backend/database"
	"tungo-app/vpn-backend/models"
	"tungo-app/vpn-backend/services/settings"
)

func TestDefaultsValidationRevisionAndPersistence(t *testing.T) {
	dir := t.TempDir()
	db, err := database.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	service, err := settings.New(db)
	if err != nil {
		t.Fatal(err)
	}
	next, err := service.Load()
	if err != nil || next != settings.Default() {
		t.Fatal("incorrect initial preferences", err)
	}
	next.ThemeMode = "dark"
	next.SelectedProfileID = "stable-id"
	next.SFXMuted = true
	saved, err := service.Save(next)
	if current, readErr := service.Load(); err != nil || readErr != nil || saved.Revision != 1 || current != saved {
		t.Fatal("preferences not confirmed", err)
	}
	if _, err := service.Save(next); err == nil {
		t.Fatal("stale preferences replaced newer revision")
	}
	for _, invalid := range []models.AppSettings{
		{Revision: 1, ThemeMode: "invalid", UIScale: 1},
		{Revision: 1, ThemeMode: "dark", UIScale: 0},
		{Revision: 1, ThemeMode: "dark", UIScale: 1, SelectedProfileID: strings.Repeat("x", 129)},
		{Revision: 1 << 53, ThemeMode: "dark", UIScale: 1},
		{Revision: 1<<53 - 1, ThemeMode: "dark", UIScale: 1},
	} {
		if _, err := service.Save(invalid); err == nil {
			t.Fatal("invalid preferences accepted")
		}
		if current, err := service.Load(); err != nil || current != saved {
			t.Fatal("invalid preferences changed confirmed state")
		}
	}
	db.Close()
	db, err = database.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	restored, err := settings.New(db)
	if current, readErr := restored.Load(); err != nil || readErr != nil || current != saved {
		t.Fatal("preferences lost after restart", err)
	}
	db.Close()
	next = saved
	next.ThemeMode = "light"
	if _, err := restored.Save(next); err == nil {
		t.Fatal("save succeeded on closed storage")
	}
	if _, err := restored.Load(); err == nil {
		t.Fatal("closed storage returned stale preferences")
	}
}

func TestInvalidStoredPreferencesAreNotReplacedByDefaults(t *testing.T) {
	db, err := database.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	// Storage persists structures; interpreting permitted values belongs here.
	if _, err := db.SaveSettings(models.AppSettings{ThemeMode: "invalid", UIScale: 1}); err != nil {
		t.Fatal(err)
	}
	if _, err := settings.New(db); err == nil {
		t.Fatal("invalid persisted settings silently replaced")
	}
}
